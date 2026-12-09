import DahliaCapture
import DahliaDomain
import DahliaFoundation

@preconcurrency import AVFoundation
import CryptoKit
import Darwin
import Foundation
import os

/// The sole mutation boundary for app-managed recording audio.
package actor RecordingAudioStore {
    package typealias BeforeFinalizationVerification = @Sendable () async -> Void

    static let signposter = OSSignposter(subsystem: "com.dahlia", category: "BatchTranscription")
    enum FilePresence: Equatable {
        case missing
        case regular
        case symbolicLink
        case inaccessible
    }

    package struct ReconciliationResult: Equatable {
        package var recoveredSegmentCount = 0
        package var failedSegmentCount = 0
        package var purgedSegmentCount = 0
        package var skippedActiveSessionCount = 0
        package var orphanCount = 0

        package init(
            recoveredSegmentCount: Int = 0,
            failedSegmentCount: Int = 0,
            purgedSegmentCount: Int = 0,
            skippedActiveSessionCount: Int = 0,
            orphanCount: Int = 0
        ) {
            self.recoveredSegmentCount = recoveredSegmentCount
            self.failedSegmentCount = failedSegmentCount
            self.purgedSegmentCount = purgedSegmentCount
            self.skippedActiveSessionCount = skippedActiveSessionCount
            self.orphanCount = orphanCount
        }
    }

    package typealias Configuration = RecordingSegmentConfiguration

    package typealias ParentDeletionSession = RecordingAudioFileLease.Session
    package typealias ParentDeletionLease = RecordingAudioFileLease.Lease

    package struct SegmentCreation {
        package let record: RecordingAudioSegmentRecord
        package let partialURL: URL

        package init(record: RecordingAudioSegmentRecord, partialURL: URL) {
            self.record = record
            self.partialURL = partialURL
        }
    }

    package struct VerifiedSegment: Sendable {
        package let segment: RecordingAudioSegmentRecord
        package let url: URL
        package let ranges: [RecordingAudioSegmentRangeRecord]

        package init(segment: RecordingAudioSegmentRecord, url: URL, ranges: [RecordingAudioSegmentRangeRecord]) {
            self.segment = segment
            self.url = url
            self.ranges = ranges
        }
    }

    struct VerificationCandidate: Sendable {
        package let index: Int
        package let record: RecordingAudioSegmentRecord
        package let url: URL
        package let ranges: [RecordingAudioSegmentRangeRecord]
        package let expectedFrameCount: Int64
        package let expectedByteCount: Int64
        package let expectedDigest: Data
        package let integrityVerifiedAt: Date

        package init(
            index: Int,
            record: RecordingAudioSegmentRecord,
            url: URL,
            ranges: [RecordingAudioSegmentRangeRecord],
            expectedFrameCount: Int64,
            expectedByteCount: Int64,
            expectedDigest: Data,
            integrityVerifiedAt: Date
        ) {
            self.index = index
            self.record = record
            self.url = url
            self.ranges = ranges
            self.expectedFrameCount = expectedFrameCount
            self.expectedByteCount = expectedByteCount
            self.expectedDigest = expectedDigest
            self.integrityVerifiedAt = integrityVerifiedAt
        }
    }

    struct SegmentVerificationFailure: Error, Sendable {
        package let segmentId: UUID
        package let error: RecordingAudioStoreError

        package init(segmentId: UUID, error: RecordingAudioStoreError) {
            self.segmentId = segmentId
            self.error = error
        }
    }

    struct SegmentVerificationFailures: Error, Sendable {
        package let failures: [SegmentVerificationFailure]

        package init(failures: [SegmentVerificationFailure]) {
            self.failures = failures
        }
    }

    enum VerificationOutcome: Sendable {
        case success(index: Int, segment: VerifiedSegment, fullyVerifiedAt: Date?)
        case failure(index: Int, failure: SegmentVerificationFailure)

        package var index: Int {
            switch self {
            case let .success(index, _, _), let .failure(index, _): index
            }
        }

        package var segment: VerifiedSegment? {
            guard case let .success(_, segment, _) = self else { return nil }
            return segment
        }

        package var fullyVerifiedAt: (UUID, Date)? {
            guard case let .success(_, segment, fullyVerifiedAt?) = self else { return nil }
            return (segment.segment.id, fullyVerifiedAt)
        }

        package var failure: SegmentVerificationFailure? {
            guard case let .failure(_, failure) = self else { return nil }
            return failure
        }
    }

    package let configuration: Configuration

    let metadata: RecordingAudioMetadataStore
    let managedRootURL: URL
    let beforeFinalizationVerification: BeforeFinalizationVerification?
    var sessionLeases: [UUID: AdvisoryFileLock] = [:]
    var readLeaseCounts: [UUID: Int] = [:]
    var lastCapacityChecks: [String: ContinuousClock.Instant] = [:]

    package init(
        metadata: RecordingAudioMetadataStore,
        managedRootURL: URL = BatchAudioStorage.managedRootURL,
        configuration: Configuration = .production,
        beforeFinalizationVerification: BeforeFinalizationVerification? = nil
    ) throws {
        self.metadata = metadata
        self.managedRootURL = managedRootURL.standardizedFileURL
        self.configuration = configuration
        self.beforeFinalizationVerification = beforeFinalizationVerification
        try Self.ensureDirectory(at: self.managedRootURL)
        try Self.repairManagedPermissions(rootURL: self.managedRootURL)
    }

    /// Holds the same per-session advisory locks used by recording and transcription
    /// while a caller stages files and commits or rolls back a parent deletion.
    package static func acquireParentDeletionLease(
        sessions: [ParentDeletionSession],
        managedRootURL: URL
    ) throws -> ParentDeletionLease {
        try RecordingAudioFileLease.acquireParentDeletionLease(sessions: sessions, managedRootURL: managedRootURL)
    }

    package func acquireSessionLease(meetingId: UUID, sessionId: UUID) throws {
        guard sessionLeases[sessionId] == nil else { return }
        let directoryURL = sessionDirectoryURL(meetingId: meetingId, sessionId: sessionId)
        guard try !Self.parentPathContainsSymbolicLink(directoryURL, stoppingAt: managedRootURL) else {
            throw RecordingAudioStoreError.invalidPath
        }
        try Self.ensureDirectory(at: directoryURL)
        let lease = try AdvisoryFileLock.acquire(at: directoryURL.appending(path: ".lease"))
        sessionLeases[sessionId] = lease
    }

    package func releaseSessionLease(sessionId: UUID) {
        sessionLeases[sessionId] = nil
    }
}
