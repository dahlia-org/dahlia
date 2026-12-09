@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {
    static func expectedIntegrityMetadata(
        for record: RecordingAudioSegmentRecord
    ) -> RecordingAudioIntegrityMetadata? {
        guard let frameCount = record.sealedFrameCount,
              let byteCount = record.byteCount,
              let sha256 = record.sha256,
              record.integrityVerifiedAt != nil else { return nil }
        return RecordingAudioIntegrityMetadata(
            frameCount: frameCount,
            sampleRate: record.sampleRate,
            channelCount: record.channelCount,
            byteCount: byteCount,
            sha256: sha256
        )
    }

    static func clippedRanges(
        _ ranges: [RecordingAudioSegmentRangeRecord],
        toSessionOffset cutoff: TimeInterval,
        in segment: RecordingAudioSegmentRecord,
        sealedFrameCount: Int64
    ) -> [RecordingAudioSegmentRangeRecord] {
        let duration = max(0, cutoff - segment.sessionStartOffsetSeconds)
        let cutoffFrame = Int64((duration * segment.sampleRate).rounded(.down))
        let availableFrameCount = min(sealedFrameCount, cutoffFrame)
        guard availableFrameCount > 0 else { return [] }

        return ranges.compactMap { range in
            guard let frameCount = range.frameCount else { return nil }
            let clippedFrameCount = min(range.startFrame + frameCount, availableFrameCount) - range.startFrame
            guard clippedFrameCount > 0 else { return nil }
            var clipped = range
            clipped.frameCount = clippedFrameCount
            return clipped
        }
    }

    static func durablyVerify(
        url: URL,
        expectedFrameCount: Int64,
        expectedSampleRate: Double,
        expectedChannelCount: Int
    ) throws -> RecordingAudioIntegrityMetadata {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw RecordingAudioStoreError.missingFile }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) == 0 else {
            throw RecordingAudioStoreError.storageUnavailable
        }
        return try verify(
            url: url,
            expectedFrameCount: expectedFrameCount,
            expectedSampleRate: expectedSampleRate,
            expectedChannelCount: expectedChannelCount
        )
    }

    static func verify(
        url: URL,
        expectedFrameCount: Int64,
        expectedSampleRate: Double,
        expectedChannelCount: Int
    ) throws -> RecordingAudioIntegrityMetadata {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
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
        guard audioFile.length == expectedFrameCount,
              audioFile.processingFormat.sampleRate == expectedSampleRate,
              Int(audioFile.processingFormat.channelCount) == expectedChannelCount else {
            throw RecordingAudioStoreError.integrityMismatch
        }
        let fileSize: Int64
        let digest: Data
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber else {
                throw RecordingAudioStoreError.storageUnavailable
            }
            fileSize = size.int64Value
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
                try Task.checkCancellation()
                hasher.update(data: data)
            }
            digest = Data(hasher.finalize())
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as RecordingAudioStoreError {
            throw error
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw RecordingAudioStoreError.missingFile
        } catch {
            throw RecordingAudioStoreError.storageUnavailable
        }
        return RecordingAudioIntegrityMetadata(
            frameCount: audioFile.length,
            sampleRate: audioFile.processingFormat.sampleRate,
            channelCount: Int(audioFile.processingFormat.channelCount),
            byteCount: fileSize,
            sha256: digest
        )
    }

    @concurrent
    static func readableFrameCountOffActor(at url: URL) async throws -> Int64 {
        try readableFrameCount(at: url)
    }

    @concurrent
    static func findOrphanPathsOffActor(rootURL: URL, knownPaths: Set<String>) async throws -> [String] {
        try findOrphanPaths(rootURL: rootURL, knownPaths: knownPaths)
    }

    @concurrent
    static func durablyVerifyOffActor(
        url: URL,
        expectedFrameCount: Int64,
        expectedSampleRate: Double,
        expectedChannelCount: Int
    ) async throws -> RecordingAudioIntegrityMetadata {
        try durablyVerify(
            url: url,
            expectedFrameCount: expectedFrameCount,
            expectedSampleRate: expectedSampleRate,
            expectedChannelCount: expectedChannelCount
        )
    }

    @concurrent
    static func verifyOffActor(
        url: URL,
        expectedFrameCount: Int64,
        expectedSampleRate: Double,
        expectedChannelCount: Int
    ) async throws -> RecordingAudioIntegrityMetadata {
        try verify(
            url: url,
            expectedFrameCount: expectedFrameCount,
            expectedSampleRate: expectedSampleRate,
            expectedChannelCount: expectedChannelCount
        )
    }
}
