@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

package extension RecordingAudioStore {
    func requestPurge(sessionId: UUID, includeFailed: Bool = false, at now: Date = .now) async throws {
        try await requestPurge(sessionId: sessionId, includeFailed: includeFailed, retentionCutoff: nil, at: now)
    }

    func requestRetentionPurge(sessionId: UUID, cutoff: Date, at now: Date = .now) async throws {
        try await requestPurge(sessionId: sessionId, includeFailed: false, retentionCutoff: cutoff, at: now)
    }

    internal func requestPurge(
        sessionId: UUID,
        includeFailed: Bool,
        retentionCutoff: Date?,
        at now: Date
    ) async throws {
        guard sessionLeases[sessionId] == nil, readLeaseCounts[sessionId] == nil else {
            throw RecordingAudioStoreError.activeSession
        }
        let temporaryLease = try await acquireTemporarySessionLease(sessionId: sessionId)
        defer { withExtendedLifetime(temporaryLease) {} }
        let didRequestPurge = try await metadata.requestPurge(
            sessionId: sessionId,
            includeFailed: includeFailed,
            retentionCutoff: retentionCutoff,
            now: now
        )
        guard didRequestPurge else { return }
        if retentionCutoff != nil {
            let archive = try await metadata.archive(sessionId: sessionId)
            if let archive {
                let files = try StoredValueJSON.decoder.decode([String: RecordingArchiveEncoder.Prepared].self, from: Data(archive.preparedJSON.utf8))
                for file in files.values {
                    try removeManagedFile(relativePath: file.relativePath)
                }
                try await metadata.expireArchive(sessionId: sessionId)
            }
        }
        try await purgePendingLocked(sessionId: sessionId, includeAmbiguousFailedFiles: includeFailed)
    }

    /// Moves every deletable segment to its terminal tombstone before a parent DB row
    /// is allowed to cascade away the only metadata reference.
    func prepareForParentDeletion(sessionIds: [UUID]) async throws {
        for sessionId in sessionIds {
            let count = try await metadata.segmentCount(sessionId: sessionId)
            guard count > 0 else { continue }
            try await requestPurge(sessionId: sessionId, includeFailed: true)
            let hasLiveReference = try await metadata.hasUnpurgedSegments(sessionId: sessionId)
            guard !hasLiveReference else { throw RecordingAudioStoreError.invalidState }
        }
    }

    func purgePending(sessionId: UUID, includeAmbiguousFailedFiles: Bool = false) async throws {
        guard sessionLeases[sessionId] == nil, readLeaseCounts[sessionId] == nil else {
            throw RecordingAudioStoreError.activeSession
        }
        let temporaryLease = try await acquireTemporarySessionLease(sessionId: sessionId)
        defer { withExtendedLifetime(temporaryLease) {} }
        try await purgePendingLocked(
            sessionId: sessionId,
            includeAmbiguousFailedFiles: includeAmbiguousFailedFiles
        )
    }
}
