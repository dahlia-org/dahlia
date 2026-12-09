@preconcurrency import AVFoundation
import DahliaFoundation
import Darwin
import Foundation
import os

extension SegmentedAudioSourceWriter {
    func rotateIfNeeded() async throws {
        guard let current else { throw RecordingAudioStoreError.invalidState }
        let targetSeconds = Self.seconds(store.configuration.targetSegmentDuration)
        guard Double(current.frameCount) / format.sampleRate >= targetSeconds else { return }
        guard pendingFinalizationCount < store.configuration.maximumFinalizingSegmentCountPerSource else {
            if !finalizationIsDelayed {
                finalizationIsDelayed = true
                eventHandler(.finalizationDelayed(source: source))
            }
            return
        }

        let nextOffset = current.record.sessionStartOffsetSeconds
            + Double(current.frameCount) / format.sampleRate
        try await beginPhysicalSegment(sessionOffsetSeconds: nextOffset, replacing: current)
    }

    func beginPhysicalSegment(sessionOffsetSeconds: TimeInterval, replacing previous: PhysicalSegment? = nil) async throws {
        let next = try await createPhysicalSegment(sessionOffsetSeconds: sessionOffsetSeconds)
        current = next
        if let previous {
            try await sealAndEnqueueFinalization(previous)
        }
    }

    private func createPhysicalSegment(sessionOffsetSeconds: TimeInterval) async throws -> PhysicalSegment {
        let creation = try await store.createWritableSegment(
            meetingId: meetingId,
            sessionId: sessionId,
            source: source,
            segmentIndex: nextSegmentIndex,
            sessionStartOffsetSeconds: sessionOffsetSeconds,
            localeIdentifier: currentLocaleIdentifier,
            sampleRate: format.sampleRate,
            channelCount: Int(format.channelCount),
            isRequiredSource: requiredSource
        )
        nextSegmentIndex += 1
        do {
            return try PhysicalSegment(creation: creation, format: format)
        } catch {
            try? await store.failWritableSegment(
                segmentId: creation.id,
                stage: "create",
                code: "writerInitializationFailed"
            )
            throw error
        }
    }

    func sealAndEnqueueFinalization(_ segment: PhysicalSegment) async throws {
        let endOffset = segment.record.sessionStartOffsetSeconds
            + Double(segment.frameCount) / format.sampleRate
        try await store.sealWritableSegment(
            segmentId: segment.record.id,
            sealedFrameCount: segment.frameCount,
            sessionEndOffsetSeconds: endOffset
        )
        segment.close()
        pendingFinalizationCount += 1
        let estimatedByteCount = segment.frameCount
            * Int64(format.channelCount)
            * Int64(MemoryLayout<Int16>.size)
        pendingFinalizationByteCount += estimatedByteCount
        oldestFinalizationStartedAt = oldestFinalizationStartedAt ?? .now
        let segmentId = segment.record.id
        let previousTask = finalizerTask
        finalizerTask = Task { [weak self, store] in
            await previousTask?.value
            do {
                try await store.finalizeWritableSegment(segmentId: segmentId)
                await self?.finalizationCompleted(byteCount: estimatedByteCount)
            } catch {
                await self?.finalizationFailed(error, byteCount: estimatedByteCount)
            }
        }
    }

    private func finalizationCompleted(byteCount: Int64) {
        pendingFinalizationCount = max(0, pendingFinalizationCount - 1)
        pendingFinalizationByteCount = max(0, pendingFinalizationByteCount - byteCount)
        if pendingFinalizationCount == 0 {
            oldestFinalizationStartedAt = nil
        }
        if finalizationIsDelayed,
           pendingFinalizationCount < store.configuration.maximumFinalizingSegmentCountPerSource {
            finalizationIsDelayed = false
            eventHandler(.finalizationRecovered(source: source))
        }
    }

    private func finalizationFailed(_ error: Error, byteCount: Int64) {
        pendingFinalizationCount = max(0, pendingFinalizationCount - 1)
        pendingFinalizationByteCount = max(0, pendingFinalizationByteCount - byteCount)
        if pendingFinalizationCount == 0 {
            oldestFinalizationStartedAt = nil
        }
        recordFailure(error)
    }

    func enforceActiveSafetyBudget(_ segment: PhysicalSegment) throws {
        let duration = Double(segment.frameCount) / format.sampleRate
        let estimatedBytes = segment.frameCount * Int64(format.channelCount) * Int64(MemoryLayout<Int16>.size)
        guard duration < Self.seconds(store.configuration.maximumActiveSegmentDuration),
              estimatedBytes < store.configuration.maximumActiveSegmentByteCount else {
            throw RecordingAudioStoreError.activeSegmentSafetyLimit
        }
    }

}
