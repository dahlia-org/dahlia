@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

package extension RecordingAudioStore {

    // Segment identity and durable audio metadata are accepted together to avoid partially initialized records.

    func createSegment(
        meetingId: UUID,
        sessionId: UUID,
        source: RecordingAudioSource,
        segmentIndex: Int,
        sessionStartOffsetSeconds: TimeInterval,
        localeIdentifier: String,
        sampleRate: Double,
        channelCount: Int,
        isRequiredSource: Bool,
        at now: Date = .now
    ) async throws -> SegmentCreation {
        guard sessionLeases[sessionId] != nil else {
            throw RecordingAudioStoreError.missingSessionLease
        }
        try ensureAvailableCapacity()

        let generationId = UUID.v7()
        let formattedIndex = segmentIndex.formatted(
            .number
                .grouping(.never)
                .precision(.integerLength(6))
        )
        let baseName = "\(source.rawValue)-\(formattedIndex)-\(generationId.uuidString.lowercased())"
        let directoryPath = "\(meetingId.uuidString)/\(sessionId.uuidString)"
        let partialRelativePath = "\(directoryPath)/\(baseName).partial.caf"
        let finalRelativePath = "\(directoryPath)/\(baseName).caf"
        let record = RecordingAudioSegmentRecord(
            id: .v7(),
            recordingSessionId: sessionId,
            source: source,
            segmentIndex: segmentIndex,
            generationId: generationId,
            state: .recording,
            partialRelativePath: partialRelativePath,
            finalRelativePath: finalRelativePath,
            sampleRate: sampleRate,
            channelCount: channelCount,
            sealedFrameCount: nil,
            sessionStartOffsetSeconds: max(0, sessionStartOffsetSeconds),
            sessionEndOffsetSeconds: nil,
            byteCount: nil,
            sha256: nil,
            finalizationStartedAt: nil,
            integrityVerifiedAt: nil,
            finalizedAt: nil,
            purgeRequestedAt: nil,
            purgedAt: nil,
            failureStage: nil,
            failureCode: nil,
            createdAt: now,
            updatedAt: now
        )
        let range = RecordingAudioSegmentRangeRecord(
            id: .v7(),
            audioSegmentId: record.id,
            startFrame: 0,
            frameCount: nil,
            sessionOffsetSeconds: record.sessionStartOffsetSeconds,
            localeIdentifier: localeIdentifier,
            createdAt: now,
            updatedAt: now
        )
        let progress = RecordingAudioSourceProgressRecord(
            recordingSessionId: sessionId,
            source: source,
            isRequired: isRequiredSource,
            captureState: .active,
            durableThroughOffsetSeconds: 0,
            lastContiguousReadySegmentIndex: nil,
            failureCode: nil,
            createdAt: now,
            updatedAt: now
        )
        try await metadata.createSegment(
            record: record,
            range: range,
            progress: progress,
            sessionId: sessionId,
            source: source,
            isRequiredSource: isRequiredSource,
            now: now
        )
        return try SegmentCreation(record: record, partialURL: safeURL(relativePath: partialRelativePath))
    }

    func nextSegmentIndex(sessionId: UUID, source: RecordingAudioSource) async throws -> Int {
        try await metadata.nextSegmentIndex(sessionId: sessionId, source: source)
    }

    func ensureAvailableCapacityIfNeeded(sessionId: UUID, source: RecordingAudioSource) throws {
        let key = "\(sessionId.uuidString):\(source.rawValue)"
        let now = ContinuousClock.now
        if let lastCheck = lastCapacityChecks[key],
           lastCheck.duration(to: now) < configuration.capacityCheckInterval {
            return
        }
        try ensureAvailableCapacity()
        lastCapacityChecks[key] = now
    }

    func markFinalizing(
        segmentId: UUID,
        sealedFrameCount: Int64,
        sessionEndOffsetSeconds: TimeInterval,
        at now: Date = .now
    ) async throws {
        try await metadata.markFinalizing(
            segmentId: segmentId,
            sealedFrameCount: sealedFrameCount,
            sessionEndOffsetSeconds: sessionEndOffsetSeconds,
            now: now
        )
    }

    func rotateLocaleRanges(
        boundaries: [RecordingAudioRangeBoundary],
        localeIdentifier: String,
        at now: Date = .now
    ) async throws {
        try await metadata.rotateLocaleRanges(boundaries: boundaries, localeIdentifier: localeIdentifier, now: now)
    }

    func finalize(segmentId: UUID) async throws -> RecordingAudioSegmentRecord {
        let record = try await fetchSegment(id: segmentId)
        guard record.state == .finalizing, let expectedFrameCount = record.sealedFrameCount else {
            throw RecordingAudioStoreError.invalidState
        }
        let partialURL = try safeURL(relativePath: record.partialRelativePath)
        let finalURL = try safeURL(relativePath: record.finalRelativePath)
        await beforeFinalizationVerification?()
        if configuration.simulatedFinalizationDelay > .zero {
            try await Task.sleep(for: configuration.simulatedFinalizationDelay)
        }
        let metadata: RecordingAudioIntegrityMetadata
        do {
            metadata = try await Self.durablyVerifyOffActor(
                url: partialURL,
                expectedFrameCount: expectedFrameCount,
                expectedSampleRate: record.sampleRate,
                expectedChannelCount: record.channelCount
            )
        } catch RecordingAudioStoreError.integrityMismatch {
            try await fail(segmentId: segmentId, stage: "finalize", code: "integrityMismatch")
            throw RecordingAudioStoreError.integrityMismatch
        } catch RecordingAudioStoreError.missingFile {
            try await fail(segmentId: segmentId, stage: "finalize", code: "missingPartial")
            throw RecordingAudioStoreError.missingFile
        } catch {
            throw error
        }
        if let expectedMetadata = Self.expectedIntegrityMetadata(for: record) {
            guard metadata == expectedMetadata else {
                try await fail(segmentId: segmentId, stage: "finalize", code: "integrityMismatch")
                throw RecordingAudioStoreError.integrityMismatch
            }
        } else {
            guard record.byteCount == nil, record.sha256 == nil, record.integrityVerifiedAt == nil else {
                try await fail(segmentId: segmentId, stage: "finalize", code: "partialIntegrityMetadata")
                throw RecordingAudioStoreError.integrityMismatch
            }
            let verifiedAt = Date.now
            try await self.metadata.checkpointIntegrity(
                segmentId: segmentId,
                byteCount: metadata.byteCount,
                sha256: metadata.sha256,
                verifiedAt: verifiedAt
            )
        }

        guard Self.filePresence(at: finalURL) == .missing else {
            try await fail(segmentId: segmentId, stage: "publish", code: "destinationExists")
            throw RecordingAudioStoreError.ambiguousFiles
        }
        do {
            try Self.publishExclusive(from: partialURL, to: finalURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: finalURL.path)
        } catch {
            throw RecordingAudioStoreError.storageUnavailable
        }
        return try await markReady(segmentId: segmentId)
    }

    func fail(segmentId: UUID, stage: String, code: String, at now: Date = .now) async throws {
        try await metadata.fail(segmentId: segmentId, stage: stage, code: code, now: now)
    }

    func markSourceEnded(sessionId: UUID, source: RecordingAudioSource, at now: Date = .now) async throws {
        try await metadata.markSourceEnded(sessionId: sessionId, source: source, now: now)
    }

    func fullyDurableThroughOffsetSeconds(sessionId: UUID) async throws -> TimeInterval {
        try await metadata.fullyDurableThroughOffsetSeconds(sessionId: sessionId)
    }

    func hasFailedSegments(sessionId: UUID) async throws -> Bool {
        try await metadata.hasFailedSegments(sessionId: sessionId)
    }
}
