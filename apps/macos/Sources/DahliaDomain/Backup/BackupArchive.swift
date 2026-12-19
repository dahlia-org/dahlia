import CryptoKit
import DahliaFoundation
import Foundation

package struct BackupArchiveManifest: Codable, Equatable, Sendable {
    package struct Entry: Codable, Equatable, Sendable {
        package let path: String
        package let size: Int64
        package let checksum: String

        package init(path: String, size: Int64, checksum: String) {
            self.path = path
            self.size = size
            self.checksum = checksum
        }
    }

    package let metadata: BackupMetadata
    package let entries: [Entry]

    package init(metadata: BackupMetadata, entries: [Entry]) {
        self.metadata = metadata
        self.entries = entries
    }
}

/// A standard tar.gz container. Extraction accepts only the manifest's regular files.
package enum BackupArchive {
    package static let pathExtension = "gz"
    package static let filenameExtension = "tar.gz"
    package static func isBackupFile(_ url: URL) -> Bool {
        url.lastPathComponent.lowercased().hasSuffix(".tar.gz")
    }

    private static let manifestLimit: Int64 = 64 * 1024 * 1024

    package static func isTarGzip(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 2) == Data([0x1F, 0x8B])
    }

    package static func isArchive(_ url: URL) throws -> Bool { try isTarGzip(url) }

    @discardableResult
    package static func create(directory: URL, metadata: BackupMetadata, paths: [String], at destination: URL) throws -> BackupArchiveManifest {
        let entries = try paths.map { path in
            let url = directory.appending(path: path)
            return try BackupArchiveManifest.Entry(
                path: path,
                size: Int64(url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0),
                checksum: "SHA-256:" + BackupService.sha256(of: url)
            )
        }
        let manifest = BackupArchiveManifest(metadata: metadata, entries: entries)
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "manifest.json"), options: .atomic)
        do {
            let archive = try TarGzipArchive(url: destination, writing: true)
            for path in ["manifest.json"] + paths {
                let url = directory.appending(path: path)
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                try archive.writeHeader(path: path, size: Int64(size))
                let input = try FileHandle(forReadingFrom: url)
                defer { try? input.close() }
                while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try archive.writeBlob(chunk)
                }
            }
            try archive.close()
        } catch is TarGzipArchive.Failure {
            throw BackupServiceError.invalidBackup
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }
        try handle.synchronize()
        return manifest
    }

    /// Checks every entry's size and checksum by streaming, without writing the contents to disk.
    package static func verify(at url: URL, matches expected: BackupArchiveManifest) throws {
        try withReader(url) { stream in
            let manifest = try readManifest(from: stream)
            guard manifest == expected else { throw BackupServiceError.invalidBackup }
            try readEntries(from: stream, manifest: manifest, into: nil)
        }
    }

    package static func readManifest(at url: URL) throws -> BackupArchiveManifest {
        try withReader(url) { stream in try readManifest(from: stream) }
    }

    package static func withExtracted<T>(at url: URL, scratchDirectory: URL, _ body: (URL, BackupArchiveManifest) throws -> T) throws -> T {
        try BackupService.ensureDirectory(scratchDirectory, fileManager: .default)
        let directory = scratchDirectory.appending(path: "dahlia-backup-\(UUID.v7())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = try withReader(url) { stream in
            let manifest = try readManifest(from: stream)
            try readEntries(from: stream, manifest: manifest, into: directory)
            return manifest
        }
        return try body(directory, manifest)
    }

    private static func readEntries(from stream: TarGzipArchive, manifest: BackupArchiveManifest, into directory: URL?) throws {
        var remaining = Dictionary(uniqueKeysWithValues: manifest.entries.map { ($0.path, $0) })
        while let header = try stream.readFileHeader() {
            let (path, size) = header
            guard let entry = remaining.removeValue(forKey: path), size == entry.size else { throw BackupServiceError.invalidBackup }
            var handle: FileHandle?
            if let directory {
                let output = directory.appending(path: path)
                try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    throw BackupServiceError.invalidBackup
                }
                handle = try FileHandle(forWritingTo: output)
            }
            defer { try? handle?.close() }
            var digest = SHA256()
            var unread = size
            while unread > 0 {
                let chunk = try stream.readBlob(count: Int(min(unread, 1_048_576)))
                digest.update(data: chunk)
                try handle?.write(contentsOf: chunk)
                unread -= Int64(chunk.count)
            }
            let checksum = "SHA-256:" + digest.finalize().map { String(format: "%02x", $0) }.joined()
            guard checksum == entry.checksum else { throw BackupServiceError.invalidBackup }
            try handle?.synchronize()
        }
        guard remaining.isEmpty else { throw BackupServiceError.invalidBackup }
    }

    private static func readManifest(from stream: TarGzipArchive) throws -> BackupArchiveManifest {
        guard let header = try stream.readFileHeader() else { throw BackupServiceError.invalidBackup }
        let (path, size) = header
        guard path == "manifest.json", size > 0, size <= manifestLimit else { throw BackupServiceError.invalidBackup }
        let data = try stream.readBlob(count: Int(size))
        let manifest = try JSONDecoder().decode(BackupArchiveManifest.self, from: data)
        guard manifest.metadata.formatVersion == BackupMetadata.currentFormatVersion, !manifest.entries.isEmpty,
              Set(manifest.entries.map(\.path)).count == manifest.entries.count,
              manifest.entries.contains(where: { $0.path == "database.sqlite" }) else { throw BackupServiceError.invalidBackup }
        for entry in manifest.entries {
            let components = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            let original = components.count == 3 && components[0] == "files" && components[2] == "original"
                && UUID(uuidString: String(components[1]))?.uuidString.lowercased() == String(components[1])
            guard entry.path == "database.sqlite" || original, entry.size >= 0,
                  entry.size <= (original ? 64 * 1024 * 1024 : 64 * 1024 * 1024 * 1024),
                  entry.checksum.hasPrefix("SHA-256:"), entry.checksum.count == 72,
                  entry.checksum.dropFirst(8).allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { throw BackupServiceError.invalidBackup }
        }
        return manifest
    }

    private static func withReader<T>(_ url: URL, _ body: (TarGzipArchive) throws -> T) throws -> T {
        guard try isTarGzip(url) else { throw BackupServiceError.invalidBackup }
        do {
            return try body(TarGzipArchive(url: url))
        } catch is TarGzipArchive.Failure {
            throw BackupServiceError.invalidBackup
        }
    }
}
