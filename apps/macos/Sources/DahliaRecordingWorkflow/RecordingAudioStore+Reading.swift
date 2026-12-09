@preconcurrency import AVFoundation
import CryptoKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Darwin
import Foundation
import os

extension RecordingAudioStore {
    typealias TranscriptionReadPlan = RecordingAudioMetadataStore.TranscriptionReadPlan
    package func withSessionReadLease<T: Sendable>(sessionId: UUID, operation: @Sendable () async throws -> T) async throws -> T {
        let lease = try await acquireTemporarySessionLease(sessionId: sessionId)
        defer { withExtendedLifetime(lease) {} }
        return try await operation()
    }

    package func withVerifiedTranscribableSegments<T: Sendable>(
        sessionId: UUID,
        operation: @Sendable ([VerifiedSegment]) async throws -> T
    ) async throws -> T {
        let temporaryLease = try await acquireTemporarySessionLease(sessionId: sessionId)
        defer { withExtendedLifetime(temporaryLease) {} }
        try await reconcilePendingSegmentsForReading(sessionId: sessionId)
        readLeaseCounts[sessionId, default: 0] += 1
        defer {
            let remaining = max(0, readLeaseCounts[sessionId, default: 1] - 1)
            readLeaseCounts[sessionId] = remaining == 0 ? nil : remaining
        }
        let readPlan = try await transcriptionReadPlan(sessionId: sessionId)
        let candidates = try await verificationCandidates(for: readPlan)
        let verified: [VerifiedSegment]
        let verificationState = Self.signposter.beginInterval("Verify CAF files")
        do {
            let outcomes = try await Self.verifyConcurrently(candidates)
            verified = outcomes
                .compactMap(\.segment)
                .filter { !$0.ranges.isEmpty }
            let refreshedVerificationDates = outcomes.compactMap(\.fullyVerifiedAt)
            if !refreshedVerificationDates.isEmpty {
                try await metadata.refreshIntegrity(checkpoints: refreshedVerificationDates)
            }
        } catch let aggregate as SegmentVerificationFailures {
            Self.signposter.endInterval("Verify CAF files", verificationState)
            for failure in aggregate.failures {
                switch failure.error {
                case .integrityMismatch:
                    try await fail(segmentId: failure.segmentId, stage: "read", code: "integrityMismatch")
                case .missingFile:
                    try await fail(segmentId: failure.segmentId, stage: "read", code: "missingFinal")
                default:
                    break
                }
            }
            throw aggregate.failures[0].error
        } catch {
            Self.signposter.endInterval("Verify CAF files", verificationState)
            throw error
        }
        Self.signposter.endInterval("Verify CAF files", verificationState)
        guard !verified.isEmpty else { throw RecordingAudioStoreError.invalidState }
        return try await operation(verified)
    }

    func verificationCandidates(for readPlan: TranscriptionReadPlan) async throws -> [VerificationCandidate] {
        let segmentIds = readPlan.records.map(\.id)
        let allRanges = try await metadata.ranges(segmentIds: segmentIds)
        let rangesBySegmentId = Dictionary(grouping: allRanges, by: \.audioSegmentId)

        var candidates: [VerificationCandidate] = []
        for (index, record) in readPlan.records.enumerated() {
            guard let expectedFrameCount = record.sealedFrameCount,
                  let expectedByteCount = record.byteCount,
                  let expectedDigest = record.sha256,
                  let integrityVerifiedAt = record.integrityVerifiedAt else {
                try await fail(segmentId: record.id, stage: "read", code: "missingIntegrityMetadata")
                throw RecordingAudioStoreError.integrityMismatch
            }
            let url = try safeURL(relativePath: record.finalRelativePath)
            var ranges = rangesBySegmentId[record.id, default: []]
            guard ranges.allSatisfy({ $0.frameCount != nil }) else {
                try await fail(segmentId: record.id, stage: "read", code: "integrityMismatch")
                throw RecordingAudioStoreError.integrityMismatch
            }
            if let cutoff = readPlan.cutoff {
                ranges = Self.clippedRanges(
                    ranges,
                    toSessionOffset: cutoff,
                    in: record,
                    sealedFrameCount: expectedFrameCount
                )
            }
            candidates.append(
                VerificationCandidate(
                    index: index,
                    record: record,
                    url: url,
                    ranges: ranges,
                    expectedFrameCount: expectedFrameCount,
                    expectedByteCount: expectedByteCount,
                    expectedDigest: expectedDigest,
                    integrityVerifiedAt: integrityVerifiedAt
                )
            )
        }
        return candidates
    }

    static func verifyConcurrently(_ candidates: [VerificationCandidate]) async throws -> [VerificationOutcome] {
        try await withThrowingTaskGroup(of: VerificationOutcome.self) { group in
            let initialCount = min(2, candidates.count)
            for candidate in candidates.prefix(initialCount) {
                group.addTask(priority: .utility) {
                    try verificationOutcome(for: candidate)
                }
            }

            var nextIndex = initialCount
            var outcomes: [VerificationOutcome] = []
            do {
                while let outcome = try await group.next() {
                    outcomes.append(outcome)
                    if nextIndex < candidates.count {
                        let candidate = candidates[nextIndex]
                        nextIndex += 1
                        group.addTask(priority: .utility) {
                            try verificationOutcome(for: candidate)
                        }
                    }
                }
            } catch {
                group.cancelAll()
                throw error
            }
            let sortedOutcomes = outcomes.sorted { $0.index < $1.index }
            let failures = sortedOutcomes.compactMap(\.failure)
            guard failures.isEmpty else {
                throw SegmentVerificationFailures(failures: failures)
            }
            return sortedOutcomes
        }
    }

    static func verificationOutcome(for candidate: VerificationCandidate) throws -> VerificationOutcome {
        do {
            let (segment, performedFullVerification) = try verify(candidate)
            return .success(
                index: candidate.index,
                segment: segment,
                fullyVerifiedAt: performedFullVerification ? .now : nil
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as SegmentVerificationFailure {
            return .failure(index: candidate.index, failure: failure)
        }
    }

    static func verify(_ candidate: VerificationCandidate) throws -> (VerifiedSegment, Bool) {
        do {
            if try unchangedSinceRecordingVerification(candidate) {
                return (
                    VerifiedSegment(segment: candidate.record, url: candidate.url, ranges: candidate.ranges),
                    false
                )
            }
            let metadata = try verify(
                url: candidate.url,
                expectedFrameCount: candidate.expectedFrameCount,
                expectedSampleRate: candidate.record.sampleRate,
                expectedChannelCount: candidate.record.channelCount
            )
            guard metadata.byteCount == candidate.expectedByteCount,
                  metadata.sha256 == candidate.expectedDigest else {
                throw RecordingAudioStoreError.integrityMismatch
            }
            return (
                VerifiedSegment(segment: candidate.record, url: candidate.url, ranges: candidate.ranges),
                true
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as RecordingAudioStoreError {
            throw SegmentVerificationFailure(segmentId: candidate.record.id, error: error)
        } catch {
            throw SegmentVerificationFailure(segmentId: candidate.record.id, error: .storageUnavailable)
        }
    }

    /// Ready CAFs are immutable after finalization. Avoid hashing their complete payload again
    /// only when both user-settable timestamps and the filesystem status-change timestamp show
    /// that nothing has touched the file since the durable checkpoint.
    static func unchangedSinceRecordingVerification(_ candidate: VerificationCandidate) throws -> Bool {
        switch filePresence(at: candidate.url) {
        case .regular:
            break
        case .missing:
            throw RecordingAudioStoreError.missingFile
        case .symbolicLink:
            throw RecordingAudioStoreError.integrityMismatch
        case .inaccessible:
            throw RecordingAudioStoreError.storageUnavailable
        }
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: candidate.url.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            throw RecordingAudioStoreError.missingFile
        } catch {
            throw RecordingAudioStoreError.storageUnavailable
        }
        guard let size = attributes[.size] as? NSNumber,
              size.int64Value == candidate.expectedByteCount,
              let modificationDate = attributes[.modificationDate] as? Date,
              modificationDate <= candidate.integrityVerifiedAt,
              try statusChangeDate(of: candidate.url) <= candidate.integrityVerifiedAt else {
            return false
        }
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: candidate.url)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw RecordingAudioStoreError.storageUnavailable
        } catch {
            throw RecordingAudioStoreError.integrityMismatch
        }
        guard audioFile.length == candidate.expectedFrameCount,
              audioFile.processingFormat.sampleRate == candidate.record.sampleRate,
              Int(audioFile.processingFormat.channelCount) == candidate.record.channelCount else {
            throw RecordingAudioStoreError.integrityMismatch
        }
        return true
    }

    /// Unlike mtime, POSIX ctime is advanced by content and metadata changes and cannot be
    /// restored through FileManager's timestamp APIs. It closes the preserved-mtime fast-path gap.
    static func statusChangeDate(of url: URL) throws -> Date {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            switch errno {
            case ENOENT:
                throw RecordingAudioStoreError.missingFile
            case EACCES, EPERM:
                throw RecordingAudioStoreError.storageUnavailable
            default:
                throw RecordingAudioStoreError.storageUnavailable
            }
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw RecordingAudioStoreError.integrityMismatch
        }
        return Date(
            timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec)
                + TimeInterval(info.st_ctimespec.tv_nsec) / 1_000_000_000
        )
    }

    static func persistedStatusCheckpoint(_ date: Date) -> Date {
        // GRDB's SQLite date representation is millisecond-granular. Round upward so
        // decoding the checkpoint cannot make an unchanged nanosecond ctime look newer.
        Date(timeIntervalSince1970: ceil(date.timeIntervalSince1970 * 1000) / 1000)
    }

    func reconcilePendingSegmentsForReading(sessionId: UUID) async throws {
        let segmentIds = try await metadata.pendingSegmentIDs(sessionId: sessionId)
        for segmentId in segmentIds {
            do {
                _ = try await reconcile(segmentId: segmentId)
            } catch RecordingAudioStoreError.integrityMismatch, RecordingAudioStoreError.missingFile {
                // Reconciliation has already persisted a terminal failed state.
                // The verified contiguous prefix can still be transcribed.
            }
        }
    }

    func transcriptionReadPlan(sessionId: UUID) async throws -> TranscriptionReadPlan {
        try await metadata.transcriptionReadPlan(sessionId: sessionId)
    }
}
