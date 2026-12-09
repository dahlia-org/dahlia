@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {
    func reconcile(segmentId: UUID) async throws -> RecordingAudioSegmentState? {
        let record = try await fetchSegment(id: segmentId)
        let partialURL = try safeURL(relativePath: record.partialRelativePath)
        let finalURL = try safeURL(relativePath: record.finalRelativePath)
        let partialPresence = Self.filePresence(at: partialURL)
        let finalPresence = Self.filePresence(at: finalURL)
        guard partialPresence != .inaccessible, finalPresence != .inaccessible else {
            throw RecordingAudioStoreError.storageUnavailable
        }
        guard partialPresence != .symbolicLink, finalPresence != .symbolicLink else {
            try await fail(segmentId: segmentId, stage: "reconcile", code: "symbolicLink")
            return .failed
        }

        switch record.state {
        case .recording:
            return try await reconcileRecording(record, partialURL: partialURL, partialPresence: partialPresence, finalPresence: finalPresence)

        case .finalizing:
            return try await reconcileFinalizing(
                record: record,
                partialURL: partialURL,
                finalURL: finalURL,
                partialPresence: partialPresence,
                finalPresence: finalPresence
            )

        case .ready:
            guard finalPresence == .regular,
                  let expected = Self.expectedIntegrityMetadata(for: record) else {
                if partialPresence == .regular {
                    try await recordIssue(record: record, relativePath: record.partialRelativePath, reason: "unexpectedPartial")
                }
                try await fail(segmentId: segmentId, stage: "reconcileReady", code: "missingOrAmbiguousFile")
                return .failed
            }
            do {
                let actual = try await Self.verifyOffActor(
                    url: finalURL,
                    expectedFrameCount: expected.frameCount,
                    expectedSampleRate: expected.sampleRate,
                    expectedChannelCount: expected.channelCount
                )
                guard actual == expected else { throw RecordingAudioStoreError.integrityMismatch }
                if partialPresence == .regular {
                    try await recordIssue(
                        record: record,
                        relativePath: record.partialRelativePath,
                        reason: "duplicatePartialPreserved"
                    )
                }
                return nil
            } catch RecordingAudioStoreError.integrityMismatch {
                try await fail(segmentId: segmentId, stage: "reconcileReady", code: "integrityMismatch")
                return .failed
            } catch RecordingAudioStoreError.missingFile {
                try await fail(segmentId: segmentId, stage: "reconcileReady", code: "missingFinal")
                return .failed
            }

        case .purgePending:
            try await purgePendingLocked(
                sessionId: record.recordingSessionId,
                includeAmbiguousFailedFiles: false
            )
            return try await (fetchSegment(id: segmentId)).state

        case .purged, .failed:
            return nil
        }
    }

    func reconcileFinalizing(
        record: RecordingAudioSegmentRecord,
        partialURL: URL,
        finalURL: URL,
        partialPresence: FilePresence,
        finalPresence: FilePresence
    ) async throws -> RecordingAudioSegmentState {
        guard record.sealedFrameCount != nil else {
            try await fail(segmentId: record.id, stage: "reconcileFinalizing", code: "missingSealedFrames")
            return .failed
        }
        if partialPresence == .regular, finalPresence == .missing {
            _ = try await finalize(segmentId: record.id)
            return .ready
        }
        guard let expected = Self.expectedIntegrityMetadata(for: record) else {
            try await fail(segmentId: record.id, stage: "reconcileFinalizing", code: "missingIntegrityMetadata")
            return .failed
        }
        if partialPresence == .missing, finalPresence == .regular {
            guard try await verify(finalURL, matches: expected) else {
                try await fail(segmentId: record.id, stage: "reconcileFinalizing", code: "integrityMismatch")
                return .failed
            }
            _ = try await markReady(segmentId: record.id)
            return .ready
        }
        guard partialPresence == .regular, finalPresence == .regular else {
            try await fail(segmentId: record.id, stage: "reconcileFinalizing", code: "missingFiles")
            return .failed
        }

        let finalMatches = try await verify(finalURL, matches: expected)
        let partialMatches = try await verify(partialURL, matches: expected)
        if finalMatches {
            try await recordIssue(record: record, relativePath: record.partialRelativePath, reason: "duplicatePartialPreserved")
            _ = try await markReady(segmentId: record.id)
            return .ready
        }
        if partialMatches {
            let recoveredRelativePath = record.finalRelativePath.replacingOccurrences(
                of: ".caf",
                with: ".recovered-\(UUID.v7().uuidString.lowercased()).caf"
            )
            let recoveredURL = try safeURL(relativePath: recoveredRelativePath)
            try await metadata.setRecoveredPath(segmentId: record.id, recoveredRelativePath: recoveredRelativePath)
            do {
                try Self.publishExclusive(from: partialURL, to: recoveredURL)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recoveredURL.path)
            } catch {
                throw RecordingAudioStoreError.storageUnavailable
            }
            try await recordIssue(record: record, relativePath: record.finalRelativePath, reason: "conflictingFinalPreserved")
            _ = try await markReady(segmentId: record.id)
            return .ready
        }
        try await fail(segmentId: record.id, stage: "reconcileFinalizing", code: "ambiguousFiles")
        return .failed
    }

    func verify(_ url: URL, matches expected: RecordingAudioIntegrityMetadata) async throws -> Bool {
        do {
            let actual = try await Self.verifyOffActor(
                url: url,
                expectedFrameCount: expected.frameCount,
                expectedSampleRate: expected.sampleRate,
                expectedChannelCount: expected.channelCount
            )
            return actual == expected
        } catch RecordingAudioStoreError.integrityMismatch {
            return false
        } catch {
            throw error
        }
    }

    private func reconcileRecording(
        _ record: RecordingAudioSegmentRecord, partialURL: URL, partialPresence: FilePresence, finalPresence: FilePresence
    ) async throws -> RecordingAudioSegmentState {
        guard partialPresence == .regular, finalPresence == .missing else {
            try await fail(
                segmentId: record.id,
                stage: "reconcileRecording",
                code: finalPresence == .regular ? "unexpectedFinal" : "missingPartial"
            )
            return .failed
        }
        let readableFrames: Int64
        do {
            readableFrames = try await Self.readableFrameCountOffActor(at: partialURL)
        } catch RecordingAudioStoreError.integrityMismatch {
            try await fail(segmentId: record.id, stage: "reconcileRecording", code: "unreadablePartial")
            return .failed
        } catch RecordingAudioStoreError.missingFile {
            try await fail(segmentId: record.id, stage: "reconcileRecording", code: "missingPartial")
            return .failed
        }
        guard readableFrames > 0 else {
            try await fail(segmentId: record.id, stage: "reconcileRecording", code: "emptyPartial")
            return .failed
        }
        let endOffset = record.sessionStartOffsetSeconds + Double(readableFrames) / record.sampleRate
        try await markFinalizing(
            segmentId: record.id,
            sealedFrameCount: readableFrames,
            sessionEndOffsetSeconds: endOffset
        )
        _ = try await finalize(segmentId: record.id)
        return .ready
    }

}
