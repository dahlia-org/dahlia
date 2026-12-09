@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {
    func purgePendingLocked(sessionId: UUID, includeAmbiguousFailedFiles: Bool) async throws {
        let records = try await metadata.purgePendingSegments(sessionId: sessionId)
        for record in records {
            let partialURL = try safeURL(relativePath: record.partialRelativePath)
            let finalURL = try safeURL(relativePath: record.finalRelativePath)
            let partialPresence = Self.filePresence(at: partialURL)
            let finalPresence = Self.filePresence(at: finalURL)
            guard partialPresence != .inaccessible, finalPresence != .inaccessible else {
                throw RecordingAudioStoreError.storageUnavailable
            }
            guard partialPresence != .symbolicLink, finalPresence != .symbolicLink else {
                throw RecordingAudioStoreError.invalidPath
            }
            let partialExists = partialPresence == .regular
            let finalExists = finalPresence == .regular
            var shouldDeletePartial = includeAmbiguousFailedFiles && partialExists
            if partialExists, !includeAmbiguousFailedFiles {
                guard let expected = Self.expectedIntegrityMetadata(for: record) else {
                    try await fail(segmentId: record.id, stage: "purge", code: "ambiguousFiles")
                    throw RecordingAudioStoreError.ambiguousFiles
                }
                let partialMatches = try await verify(partialURL, matches: expected)
                let finalMatches: Bool = if finalExists {
                    try await verify(finalURL, matches: expected)
                } else {
                    true
                }
                guard partialMatches, finalMatches else {
                    try await fail(segmentId: record.id, stage: "purge", code: "ambiguousFiles")
                    throw RecordingAudioStoreError.ambiguousFiles
                }
                shouldDeletePartial = true
            }
            do {
                if finalExists {
                    try removeManagedFile(relativePath: record.finalRelativePath)
                }
                if shouldDeletePartial {
                    try removeManagedFile(relativePath: record.partialRelativePath)
                }
            } catch {
                throw RecordingAudioStoreError.storageUnavailable
            }
            let purgedAt = Date.now
            try await metadata.markPurged(segmentId: record.id, purgedAt: purgedAt)
        }
        try await removePurgedSessionDirectoryIfPossible(sessionId: sessionId)
    }

    func acquireTemporarySessionLease(sessionId: UUID) async throws -> AdvisoryFileLock {
        guard sessionLeases[sessionId] == nil else {
            throw RecordingAudioStoreError.activeSession
        }
        let meetingId = try await metadata.meetingID(sessionId: sessionId)
        return try Self.acquireTemporaryLease(
            at: sessionDirectoryURL(meetingId: meetingId, sessionId: sessionId).appending(path: ".lease")
        )
    }

    func markReady(segmentId: UUID, at finalizedAt: Date = .now) async throws -> RecordingAudioSegmentRecord {
        let checkpointRecord = try await fetchSegment(id: segmentId)
        let finalURL = try safeURL(relativePath: checkpointRecord.finalRelativePath)
        let fileStatusChangeDate = try Self.statusChangeDate(of: finalURL)
        let persistedStatusCheckpoint = Self.persistedStatusCheckpoint(fileStatusChangeDate)
        return try await metadata.markReady(
            checkpointRecord: checkpointRecord,
            persistedStatusCheckpoint: persistedStatusCheckpoint,
            finalizedAt: finalizedAt
        )
    }

    func recordIssue(
        record: RecordingAudioSegmentRecord,
        relativePath: String,
        reason: String,
        at now: Date = .now
    ) async throws {
        try await metadata.recordIssue(record: record, relativePath: relativePath, reason: reason, now: now)
    }

    func recordOrphans(at now: Date = .now) async throws -> Int {
        let knownPaths = try await metadata.knownPaths()
        let rootURL = managedRootURL
        let orphanPaths = try await Self.findOrphanPathsOffActor(rootURL: rootURL, knownPaths: knownPaths)
        try await metadata.recordOrphans(orphanPaths: orphanPaths, now: now)
        return orphanPaths.count
    }
}
