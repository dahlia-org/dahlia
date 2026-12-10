import DahliaFoundation
import Foundation
import GRDB

/// Immutable local image files and their integrity index.
public final class ScreenshotFileStore: Sendable {
    public static var defaultDirectory: URL { ScreenshotStorageLocation.directory }

    /// Where external tools such as Obsidian read a retained original.
    public static func originalFileURL(reference: String) -> URL? {
        ScreenshotStorageLocation.originalFileURL(reference: reference)
    }

    package let directory: URL
    private let index: DatabaseQueue
    private let readOnly: Bool

    public init(directory: URL = defaultDirectory, readOnly: Bool = false) throws {
        self.directory = directory
        self.readOnly = readOnly
        if !readOnly { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        var configuration = Configuration()
        configuration.readonly = readOnly
        configuration.busyMode = .timeout(5)
        index = try DatabaseQueue(path: directory.appending(path: "index.sqlite").path, configuration: configuration)
        if !readOnly {
            // WAL keeps helper reads independent of writes and avoids DELETE-mode lock upgrades.
            try index.writeWithoutTransaction { db in
                try db.execute(sql: "PRAGMA journal_mode = WAL")
            }
            try index.write { db in
                try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS images (
                    key TEXT PRIMARY KEY, mimeType TEXT NOT NULL, variant TEXT NOT NULL,
                    byteCount INTEGER NOT NULL, digest TEXT NOT NULL, accessedAt REAL NOT NULL, sourceHash TEXT
                )
                """)
                if try !db.columns(in: "images").contains(where: { $0.name == "sourceHash" }) {
                    try db.execute(sql: "ALTER TABLE images ADD COLUMN sourceHash TEXT")
                }
            }
        }
        // An interrupted registration can leave a file without an index row. Never delete it at open.
    }

    /// Presence-only lookup; bytes are not read or verified. The file has no extension.
    public func existingOriginalFileURL(for source: ScreenshotRemoteReference) -> URL? {
        let url = directory.appending(path: source.cacheKey(variant: .original))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func read(
        _ source: ScreenshotRemoteReference,
        variant: ScreenshotVariant,
        expectedSourceHash: String? = nil,
        recordAccess _: Bool = true
    ) throws -> ScreenshotContent? {
        let key = source.cacheKey(variant: variant, sourceHash: expectedSourceHash)
        let row = try index.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM images WHERE key = ?", arguments: [key])
        }
        guard let row else { return nil }
        if variant != .original {
            let requiredSourceHash = expectedSourceHash ?? source.contentHash
            guard row.hasColumn("sourceHash"), row["sourceHash"] as String? == requiredSourceHash else { return nil }
        }
        let url = directory.appending(path: key)
        if variant != .original, !FileManager.default.fileExists(atPath: url.path) { return nil }
        let bytes = try Data(contentsOf: url)
        guard bytes.count == row["byteCount"] as Int,
              ScreenshotRemoteReference.digest(bytes) == row["digest"] as String,
              variant != .original || row["digest"] as String == source.contentHash else {
            throw ScreenshotContentError.integrityFailure
        }
        return ScreenshotContent(data: bytes, mimeType: row["mimeType"], variant: variant)
    }

    public func touch(
        _ source: ScreenshotRemoteReference,
        variant: ScreenshotVariant = .original,
        sourceHash: String? = nil,
        now: Date = .now
    ) throws {
        guard !readOnly else { throw ScreenshotContentError.unavailable }
        try index.write { db in
            try db.execute(
                sql: "UPDATE images SET accessedAt = ? WHERE key IN (?, ?)",
                arguments: [now.timeIntervalSince1970, source.cacheKey(variant: variant, sourceHash: sourceHash), source.cacheKey(variant: .original)]
            )
        }
    }

    public func write(
        _ content: ScreenshotContent,
        source: ScreenshotRemoteReference,
        sourceHash: String? = nil,
        required: Bool = false,
        recordAccess: Bool = true,
        now: Date = .now
    ) throws {
        guard !readOnly else { throw ScreenshotContentError.unavailable }
        guard content.variant != .original || ScreenshotRemoteReference.digest(content.data) == source.contentHash else {
            throw ScreenshotContentError.integrityFailure
        }
        let storedSourceHash = content.variant == .original ? source.contentHash : (sourceHash ?? source.contentHash)
        let key = source.cacheKey(variant: content.variant, sourceHash: storedSourceHash)
        let file = directory.appending(path: key)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let storedBytes: Data
        if content.variant != .original {
            storedBytes = try publishDerived(content.data, at: file)
        } else if FileManager.default.fileExists(atPath: file.path) {
            let existing = try Data(contentsOf: file)
            if existing != content.data {
                guard !required else { throw ScreenshotContentError.integrityFailure }
                try content.data.write(to: file, options: .atomic)
            }
            storedBytes = content.data
        } else {
            try content.data.write(to: file, options: .atomic)
            storedBytes = content.data
        }
        if required {
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.synchronize()
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try index.write { db in
            try db.execute(sql: """
            INSERT INTO images (key, mimeType, variant, byteCount, digest, accessedAt, sourceHash) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET mimeType = excluded.mimeType, variant = excluded.variant,
                byteCount = excluded.byteCount, digest = excluded.digest, sourceHash = excluded.sourceHash,
                accessedAt = CASE WHEN ? THEN excluded.accessedAt ELSE images.accessedAt END
            """, arguments: [
                key,
                content.mimeType,
                content.variant.rawValue,
                storedBytes.count,
                ScreenshotRemoteReference.digest(storedBytes),
                now.timeIntervalSince1970,
                storedSourceHash,
                recordAccess,
            ])
            if recordAccess {
                try db.execute(
                    sql: "UPDATE images SET accessedAt = ? WHERE key = ?",
                    arguments: [now.timeIntervalSince1970, source.cacheKey(variant: .original)]
                )
            }
        }
        // No implicit eviction: only the app can inspect pending operations and transient readers.
    }

    /// A completed variant never changes. Concurrent generators adopt the first atomically published file.
    private func publishDerived(_ data: Data, at file: URL) throws -> Data {
        if FileManager.default.fileExists(atPath: file.path) { return try Data(contentsOf: file) }
        let temporary = file.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .atomic)
        do {
            try FileManager.default.moveItem(at: temporary, to: file)
            return data
        } catch CocoaError.fileWriteFileExists {
            return try Data(contentsOf: file)
        }
    }

    /// Deletes every stored representation of a file that no database reference points to anymore.
    public func remove(_ source: ScreenshotRemoteReference) throws {
        guard !readOnly else { throw ScreenshotContentError.unavailable }
        try index.write { db in
            try db.execute(sql: "DELETE FROM images WHERE key LIKE ?", arguments: [source.cacheDirectoryKey + "/%"])
        }
        // A failed commit must leave every original available; unindexed files are safe to retain.
        let folder = directory.appending(path: source.cacheDirectoryKey)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

}
