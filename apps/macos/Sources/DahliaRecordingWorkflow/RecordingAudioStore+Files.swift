@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {
    static func findOrphanPaths(rootURL: URL, knownPaths: Set<String>) throws -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var orphanPaths: [String] = []
        let rootPrefix = rootURL.path + "/"
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values.isRegularFile == true,
                  url.pathExtension == "caf",
                  url.path.hasPrefix(rootPrefix) else { continue }
            let relativePath = String(url.path.dropFirst(rootPrefix.count))
            guard !knownPaths.contains(relativePath) else { continue }
            orphanPaths.append(relativePath)
        }
        return orphanPaths
    }

    func fetchSegment(id: UUID) async throws -> RecordingAudioSegmentRecord {
        try await metadata.segment(id: id)
    }

    func ensureAvailableCapacity() throws {
        let values = try managedRootURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let capacity = values.volumeAvailableCapacityForImportantUsage,
           capacity < configuration.minimumAvailableCapacity {
            throw RecordingAudioStoreError.diskSpaceLow
        }
    }

    func sessionDirectoryURL(meetingId: UUID, sessionId: UUID) -> URL {
        Self.sessionDirectoryURL(
            meetingId: meetingId,
            sessionId: sessionId,
            managedRootURL: managedRootURL
        )
    }

    static func sessionDirectoryURL(
        meetingId: UUID,
        sessionId: UUID,
        managedRootURL: URL
    ) -> URL {
        RecordingAudioFileLease.sessionDirectoryURL(meetingId: meetingId, sessionId: sessionId, managedRootURL: managedRootURL)
    }

    static func acquireTemporaryLease(at url: URL) throws -> AdvisoryFileLock {
        try RecordingAudioFileLease.acquireTemporaryLease(at: url)
    }

    func safeURL(relativePath: String) throws -> URL {
        guard !relativePath.isEmpty, !relativePath.hasPrefix("/") else {
            throw RecordingAudioStoreError.invalidPath
        }
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw RecordingAudioStoreError.invalidPath
        }
        let candidate = managedRootURL.appending(path: relativePath).standardizedFileURL
        let rootPrefix = managedRootURL.path.hasSuffix("/") ? managedRootURL.path : managedRootURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix),
              try !Self.parentPathContainsSymbolicLink(candidate, stoppingAt: managedRootURL) else {
            throw RecordingAudioStoreError.invalidPath
        }
        return candidate
    }

    static func ensureDirectory(at url: URL) throws {
        try RecordingAudioFileLease.ensureDirectory(at: url)
    }

    static func repairManagedPermissions(rootURL: URL) throws {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else { return }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            )
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                try setPOSIXPermissionsIfNeeded(at: url, permissions: 0o700)
            } else if values.isRegularFile == true {
                try setPOSIXPermissionsIfNeeded(at: url, permissions: 0o600)
            }
        }
    }

    static func setPOSIXPermissionsIfNeeded(at url: URL, permissions: mode_t) throws {
        try RecordingAudioFileLease.setPOSIXPermissionsIfNeeded(at: url, permissions: permissions)
    }

    func removeManagedFile(relativePath: String) throws {
        _ = try safeURL(relativePath: relativePath)
        let components = relativePath.split(separator: "/").map(String.init)
        guard let leaf = components.last else { throw RecordingAudioStoreError.invalidPath }
        var descriptor = open(managedRootURL.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw RecordingAudioStoreError.storageUnavailable }
        defer { close(descriptor) }
        for component in components.dropLast() {
            let next = openat(descriptor, component, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard next >= 0 else { throw RecordingAudioStoreError.invalidPath }
            close(descriptor)
            descriptor = next
        }
        guard unlinkat(descriptor, leaf, 0) == 0 else {
            if errno == ENOENT { return }
            throw RecordingAudioStoreError.storageUnavailable
        }
    }

    func removePurgedSessionDirectoryIfPossible(sessionId: UUID) async throws {
        let context = try await metadata.purgeContext(sessionId: sessionId)
        guard let context, !context.hasUnpurgedSegments else { return }

        let meetingPath = context.meetingId.uuidString
        let sessionPath = "\(meetingPath)/\(sessionId.uuidString)"
        try removeManagedFile(relativePath: "\(sessionPath)/.lease")
        try removeManagedDirectory(relativePath: sessionPath)
        try removeManagedDirectory(relativePath: meetingPath)
    }

    func removeManagedDirectory(relativePath: String) throws {
        _ = try safeURL(relativePath: "\(relativePath)/placeholder")
        let components = relativePath.split(separator: "/").map(String.init)
        guard let leaf = components.last else { throw RecordingAudioStoreError.invalidPath }
        var descriptor = open(managedRootURL.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw RecordingAudioStoreError.storageUnavailable }
        defer { close(descriptor) }
        for component in components.dropLast() {
            let next = openat(descriptor, component, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard next >= 0 else {
                if errno == ENOENT { return }
                throw RecordingAudioStoreError.invalidPath
            }
            close(descriptor)
            descriptor = next
        }
        guard unlinkat(descriptor, leaf, AT_REMOVEDIR) == 0 else {
            if errno == ENOENT || errno == ENOTEMPTY { return }
            throw RecordingAudioStoreError.storageUnavailable
        }
    }

    static func parentPathContainsSymbolicLink(_ fileURL: URL, stoppingAt rootURL: URL) throws -> Bool {
        try RecordingAudioFileLease.parentPathContainsSymbolicLink(fileURL, stoppingAt: rootURL)
    }

    static func filePresence(at url: URL) -> FilePresence {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            return errno == ENOENT ? .missing : .inaccessible
        }
        if info.st_mode & S_IFMT == S_IFLNK { return .symbolicLink }
        return info.st_mode & S_IFMT == S_IFREG ? .regular : .inaccessible
    }

    static func publishExclusive(from sourceURL: URL, to destinationURL: URL) throws {
        guard renamex_np(sourceURL.path, destinationURL.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw RecordingAudioStoreError.ambiguousFiles }
            throw RecordingAudioStoreError.storageUnavailable
        }
    }

    static func readableFrameCount(at url: URL) throws -> Int64 {
        do {
            return try AVAudioFile(forReading: url).length
        } catch let error as CocoaError where [
            .fileReadNoPermission,
            .fileReadNoSuchFile,
        ].contains(error.code) {
            throw error.code == .fileReadNoSuchFile
                ? RecordingAudioStoreError.missingFile
                : RecordingAudioStoreError.storageUnavailable
        } catch {
            throw RecordingAudioStoreError.integrityMismatch
        }
    }
}
