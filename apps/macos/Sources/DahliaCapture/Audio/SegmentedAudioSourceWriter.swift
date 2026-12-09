@preconcurrency import AVFoundation
import DahliaFoundation
import Darwin
import Foundation
import os

package actor SegmentedAudioSourceWriter {
    package typealias BeforeConsumingChunk = @Sendable () async -> Void

    package struct BacklogSnapshot: Equatable {
        package let segmentCount: Int
        package let pendingByteCount: Int64
        package let oldestFinalizationStartedAt: Date?

        package init(segmentCount: Int, pendingByteCount: Int64, oldestFinalizationStartedAt: Date? = nil) {
            self.segmentCount = segmentCount
            self.pendingByteCount = pendingByteCount
            self.oldestFinalizationStartedAt = oldestFinalizationStartedAt
        }
    }

    package enum Event {
        case finalizationDelayed(source: RecordingAudioSource)
        case finalizationRecovered(source: RecordingAudioSource)
        case failed(source: RecordingAudioSource, error: RecordingAudioStoreError)
    }

    package typealias EventHandler = @Sendable (Event) -> Void

    struct AudioChunk {
        package let data: Data
        package let frameCount: AVAudioFrameCount

        package init(data: Data, frameCount: AVAudioFrameCount) {
            self.data = data
            self.frameCount = frameCount
        }
    }

    private struct CallbackState {
        package var acceptedFrameCount: Int64 = 0
        package var error: RecordingAudioStoreError?
        package var isAcceptingBuffers = true

        package init(acceptedFrameCount: Int64 = 0, error: RecordingAudioStoreError? = nil, isAcceptingBuffers: Bool = true) {
            self.acceptedFrameCount = acceptedFrameCount
            self.error = error
            self.isAcceptingBuffers = isAcceptingBuffers
        }
    }

    final class PhysicalSegment {
        package let record: RecordingSegmentCreation
        var frameCount: Int64 = 0
        private var audioFile: AVAudioFile?

        package init(creation: RecordingSegmentCreation, format: AVAudioFormat) throws {
            record = creation
            let descriptor = open(
                creation.partialURL.path,
                O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW,
                mode_t(0o600)
            )
            guard descriptor >= 0 else {
                throw RecordingAudioStoreError.storageUnavailable
            }
            guard fchmod(descriptor, mode_t(0o600)) == 0 else {
                Darwin.close(descriptor)
                throw RecordingAudioStoreError.storageUnavailable
            }
            Darwin.close(descriptor)
            audioFile = try AVAudioFile(
                forWriting: creation.partialURL,
                settings: format.settings,
                commonFormat: .pcmFormatInt16,
                interleaved: false
            )
        }

        func write(_ chunk: AudioChunk, format: AVAudioFormat) throws {
            guard let audioFile,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk.frameCount),
                  let channelData = buffer.int16ChannelData else {
                throw RecordingAudioStoreError.storageUnavailable
            }
            chunk.data.copyBytes(
                to: UnsafeMutableRawBufferPointer(start: channelData[0], count: chunk.data.count)
            )
            buffer.frameLength = chunk.frameCount
            try audioFile.write(from: buffer)
            frameCount += Int64(chunk.frameCount)
        }

        package func close() {
            audioFile = nil
        }
    }

    private struct BoundaryWaiter {
        package let targetFrame: Int64
        package let continuation: CheckedContinuation<RecordingAudioRangeBoundary?, Never>

        package init(targetFrame: Int64, continuation: CheckedContinuation<RecordingAudioRangeBoundary?, Never>) {
            self.targetFrame = targetFrame
            self.continuation = continuation
        }
    }

    private nonisolated let continuation: AsyncStream<AudioChunk>.Continuation
    private nonisolated let callbackState = OSAllocatedUnfairLock(initialState: CallbackState())

    package nonisolated let source: RecordingAudioSource
    package nonisolated let format: AVAudioFormat

    private let stream: AsyncStream<AudioChunk>
    let store: any RecordingSegmentRepository
    let meetingId: UUID
    let sessionId: UUID
    let requiredSource: Bool
    let eventHandler: EventHandler
    private let beforeConsumingChunk: BeforeConsumingChunk?
    var currentLocaleIdentifier: String
    var nextSegmentIndex: Int
    var current: PhysicalSegment?
    private var writerTask: Task<Void, Never>?
    var finalizerTask: Task<Void, Never>?
    var pendingFinalizationCount = 0
    var pendingFinalizationByteCount: Int64 = 0
    var oldestFinalizationStartedAt: Date?
    private var totalProcessedFrameCount: Int64 = 0
    private var boundaryWaiters: [BoundaryWaiter] = []
    private var pendingBoundaryCommitCount = 0
    private var boundaryCommitWaiter: CheckedContinuation<Void, Never>?
    private var isConsuming = false
    var finalizationIsDelayed = false
    private var writeError: RecordingAudioStoreError?

    package nonisolated var acceptedFrameCount: Int64 {
        callbackState.withLock(\.acceptedFrameCount)
    }

    package init(
        source: RecordingAudioSource,
        format: AVAudioFormat,
        store: any RecordingSegmentRepository,
        meetingId: UUID,
        sessionId: UUID,
        locale: Locale,
        firstSegmentIndex: Int,
        requiredSource: Bool,
        beforeConsumingChunk: BeforeConsumingChunk? = nil,
        eventHandler: @escaping EventHandler
    ) {
        let pair = AsyncStream.makeStream(
            of: AudioChunk.self,
            bufferingPolicy: .bufferingOldest(256)
        )
        stream = pair.stream
        continuation = pair.continuation
        self.source = source
        self.format = format
        self.store = store
        self.meetingId = meetingId
        self.sessionId = sessionId
        self.currentLocaleIdentifier = locale.identifier
        self.nextSegmentIndex = firstSegmentIndex
        self.requiredSource = requiredSource
        self.beforeConsumingChunk = beforeConsumingChunk
        self.eventHandler = eventHandler
    }

    package func start(sessionOffsetSeconds: TimeInterval) async throws {
        guard current == nil else { return }
        try await beginPhysicalSegment(sessionOffsetSeconds: sessionOffsetSeconds)
        if let beforeConsumingChunk {
            writerTask = Task { [weak self, stream, beforeConsumingChunk] in
                for await chunk in stream {
                    await beforeConsumingChunk()
                    await self?.consume(chunk)
                }
            }
        } else {
            writerTask = Task { [weak self, stream] in
                for await chunk in stream {
                    await self?.consume(chunk)
                }
            }
        }
    }

    package nonisolated func appendBuffer(_ buffer: AVAudioPCMBuffer) {
        guard buffer.format.commonFormat == .pcmFormatInt16,
              buffer.format.channelCount == 1,
              let channelData = buffer.int16ChannelData else {
            failCallback(.storageUnavailable)
            return
        }
        let frameCount = buffer.frameLength
        guard frameCount > 0 else { return }
        let data = Data(
            bytes: channelData[0],
            count: Int(frameCount) * MemoryLayout<Int16>.size
        )
        callbackState.withLock { state in
            guard state.isAcceptingBuffers else { return }
            switch continuation.yield(AudioChunk(data: data, frameCount: frameCount)) {
            case .enqueued:
                state.acceptedFrameCount += Int64(frameCount)
            case .dropped, .terminated:
                state.error = .writeQueueOverflow
                state.isAcceptingBuffers = false
            @unknown default:
                state.error = .writeQueueOverflow
                state.isAcceptingBuffers = false
            }
        }
    }

    @discardableResult
    package nonisolated func seal() -> Int64 {
        callbackState.withLock { state in
            state.isAcceptingBuffers = false
            return state.acceptedFrameCount
        }
    }

    package func captureLocaleBoundary() async -> RecordingAudioRangeBoundary? {
        guard writeError == nil else { return nil }
        let targetFrame = acceptedFrameCount
        if totalProcessedFrameCount >= targetFrame,
           !isConsuming || pendingBoundaryCommitCount > 0 {
            guard let boundary = currentBoundary() else { return nil }
            pendingBoundaryCommitCount += 1
            return boundary
        }
        return await withCheckedContinuation { continuation in
            boundaryWaiters.append(BoundaryWaiter(targetFrame: targetFrame, continuation: continuation))
        }
    }

    package func commitLocale(_ locale: Locale) {
        currentLocaleIdentifier = locale.identifier
        completeBoundaryCommit()
    }

    package func cancelLocaleBoundary() {
        completeBoundaryCommit()
    }

    package func backlogSnapshot() -> BacklogSnapshot {
        BacklogSnapshot(
            segmentCount: pendingFinalizationCount,
            pendingByteCount: pendingFinalizationByteCount,
            oldestFinalizationStartedAt: oldestFinalizationStartedAt
        )
    }

    package func finish() async throws {
        seal()
        resumeAllBoundaryWaiters(returning: nil)
        cancelAllBoundaryCommits()
        continuation.finish()
        await writerTask?.value
        writerTask = nil

        if let callbackError = callbackState.withLock(\.error) {
            writeError = writeError ?? callbackError
        }
        if let current {
            self.current = nil
            do {
                try await sealAndEnqueueFinalization(current)
            } catch {
                recordFailure(error)
            }
        }
        await finalizerTask?.value
        finalizerTask = nil
        try await store.endWritableSource(sessionId: sessionId, source: source)
        if let writeError {
            throw writeError
        }
    }

    private func consume(_ chunk: AudioChunk) async {
        await waitForBoundaryCommits()
        guard writeError == nil else { return }
        isConsuming = true
        defer { isConsuming = false }
        do {
            try await rotateIfNeeded()
            guard let current else { throw RecordingAudioStoreError.invalidState }
            try await store.ensureAvailableCapacityIfNeeded(sessionId: sessionId, source: source)
            try current.write(chunk, format: format)
            totalProcessedFrameCount += Int64(chunk.frameCount)
            let resumedBoundary = resumeBoundaryWaitersIfNeeded()
            try enforceActiveSafetyBudget(current)
            if resumedBoundary {
                await waitForBoundaryCommits()
            }
        } catch {
            recordFailure(error)
        }
    }

    private func currentBoundary() -> RecordingAudioRangeBoundary? {
        guard let current else { return nil }
        return RecordingAudioRangeBoundary(
            source: source,
            segmentId: current.record.id,
            frame: current.frameCount,
            sessionOffsetSeconds: current.record.sessionStartOffsetSeconds
                + Double(current.frameCount) / format.sampleRate
        )
    }

    private func resumeBoundaryWaitersIfNeeded() -> Bool {
        let ready = boundaryWaiters.filter { totalProcessedFrameCount >= $0.targetFrame }
        boundaryWaiters.removeAll { totalProcessedFrameCount >= $0.targetFrame }
        guard !ready.isEmpty else { return false }
        guard let boundary = currentBoundary() else {
            for waiter in ready {
                waiter.continuation.resume(returning: nil)
            }
            return false
        }
        pendingBoundaryCommitCount += ready.count
        for waiter in ready {
            waiter.continuation.resume(returning: boundary)
        }
        return true
    }

    func recordFailure(_ error: Error) {
        let storageError = error as? RecordingAudioStoreError ?? .storageUnavailable
        if writeError == nil {
            writeError = storageError
            failCallback(storageError)
            resumeAllBoundaryWaiters(returning: nil)
            cancelAllBoundaryCommits()
            eventHandler(.failed(source: source, error: storageError))
        }
    }

    private func waitForBoundaryCommits() async {
        guard pendingBoundaryCommitCount > 0 else { return }
        await withCheckedContinuation { continuation in
            boundaryCommitWaiter = continuation
        }
    }

    private func completeBoundaryCommit() {
        guard pendingBoundaryCommitCount > 0 else { return }
        pendingBoundaryCommitCount -= 1
        guard pendingBoundaryCommitCount == 0 else { return }
        boundaryCommitWaiter?.resume()
        boundaryCommitWaiter = nil
    }

    private func cancelAllBoundaryCommits() {
        pendingBoundaryCommitCount = 0
        boundaryCommitWaiter?.resume()
        boundaryCommitWaiter = nil
    }

    private func resumeAllBoundaryWaiters(returning boundary: RecordingAudioRangeBoundary?) {
        let waiters = boundaryWaiters
        boundaryWaiters.removeAll()
        for waiter in waiters {
            waiter.continuation.resume(returning: boundary)
        }
    }

    private nonisolated func failCallback(_ error: RecordingAudioStoreError) {
        callbackState.withLock { state in
            state.error = state.error ?? error
            state.isAcceptingBuffers = false
        }
    }

    static func seconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
