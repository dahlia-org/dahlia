import DahliaFoundation
import Foundation
import os

extension TranscriptionEventPipeline {
    func admitDurablePersistenceEvent(_ event: TranscriptionEvent) async {
        activeAdmissionCount += 1
        defer {
            activeAdmissionCount -= 1
            if !isAcceptingEvents { needsDeferredUIReload = true }
            if activeAdmissionCount == 0 {
                let waiters = admissionDrainWaiters
                admissionDrainWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        }
        while !backlogLimits.admits(
            eventCount: persistenceIngressTimes.count, textByteCount: queuedPersistenceTextByteCount,
            addingEvents: 1, addingBytes: event.durableTextByteCount
        ) {
            if waitingAdmissions.isEmpty { persistenceContinuation.yield(.capacityFlush) }
            await withCheckedContinuation { waitingAdmissions.append($0) }
        }
        enqueueDurablePersistenceEvent(event)
    }

    private func enqueueDurablePersistenceEvent(_ event: TranscriptionEvent) {
        let queuedEvent = QueuedPersistenceEvent(
            event: event,
            enqueuedAt: .now,
            textByteCount: event.durableTextByteCount
        )
        switch persistenceContinuation.yield(.event(queuedEvent)) {
        case .enqueued:
            queuedPersistenceTextByteCount += queuedEvent.textByteCount
            persistenceIngressTimes.append(queuedEvent.enqueuedAt)
            persistenceHighWaterEventCount = max(
                persistenceHighWaterEventCount,
                persistenceIngressTimes.count
            )
            persistenceHighWaterTextByteCount = max(
                persistenceHighWaterTextByteCount,
                queuedPersistenceTextByteCount
            )
        case .dropped, .terminated:
            // The actor closes acceptance before the stream, so accepted durable events
            // cannot reach this branch.
            assertionFailure("Durable persistence stream rejected an accepted event")
        @unknown default:
            assertionFailure("Unknown durable persistence stream yield result")
        }
    }

    private func enqueuePersistenceBatch(_ event: QueuedPersistenceEvent) {
        pendingPersistenceEvents.append(event)
        schedulePersistenceBatchIfNeeded()
    }

    func consumePersistenceItem(_ item: PersistenceItem) async {
        switch item {
        case let .event(event):
            enqueuePersistenceBatch(event)
        case let .flush(continuation):
            await finishPersistenceBatches()
            do {
                try await persistenceFlushSink()
                continuation.resume(returning: .success(()))
            } catch {
                recordPersistenceError(error)
                continuation.resume(returning: .failure(error))
            }
        case let .reset(continuation):
            await finishPersistenceBatches()
            do {
                try await persistenceResetSink()
                continuation.resume(returning: .success(()))
            } catch {
                recordPersistenceError(error)
                continuation.resume(returning: .failure(error))
            }
        case .capacityFlush:
            await finishPersistenceBatches()
        case let .scheduledFlush(generation):
            guard generation == persistenceBatchGeneration else { return }
            persistenceBatchTask = nil
            await flushPersistenceBatch()
        }
    }

    func flushPersistenceThroughCurrentPosition() async -> Result<Void, Error> {
        guard isPersistenceStreamOpen else { return .failure(CancellationError()) }
        return await withCheckedContinuation { continuation in
            persistenceContinuation.yield(.flush(continuation))
        }
    }

    private func schedulePersistenceBatchIfNeeded() {
        guard persistenceBatchTask == nil else { return }
        persistenceBatchGeneration &+= 1
        let generation = persistenceBatchGeneration
        let persistenceBatchSleep = persistenceBatchSleep
        let persistenceContinuation = persistenceContinuation
        persistenceBatchTask = Task {
            do {
                try await persistenceBatchSleep()
            } catch {
                guard !Task.isCancelled else { return }
            }
            persistenceContinuation.yield(.scheduledFlush(generation))
        }
    }

    private func flushPersistenceBatch() async {
        guard !pendingPersistenceEvents.isEmpty else {
            persistenceBatchTask = nil
            return
        }

        let queuedEvents = pendingPersistenceEvents
        pendingPersistenceEvents.removeAll(keepingCapacity: true)
        let events = queuedEvents.map(\.event)
        let batchTextByteCount = queuedEvents.reduce(0) { $0 + $1.textByteCount }
        let queueWait = queuedEvents.first?.enqueuedAt.duration(to: .now) ?? .zero
        maximumPersistenceQueueWait = max(maximumPersistenceQueueWait, queueWait)
        let sinkStartedAt = ContinuousClock.now
        do {
            try await persistenceSink(events)
        } catch {
            recordPersistenceError(error)
        }
        lastPersistenceSinkDuration = sinkStartedAt.duration(to: .now)
        queuedPersistenceTextByteCount -= batchTextByteCount
        persistenceIngressTimes.removeFirst(queuedEvents.count)
        let waiting = waitingAdmissions
        waitingAdmissions.removeAll()
        waiting.forEach { $0.resume() }
        let oldestPendingAge = persistenceIngressTimes.first.map { $0.duration(to: .now) }
        Self.persistenceLogger.debug(
            """
            Pipeline persistence batch events=\(events.count, privacy: .public) \
            textBytes=\(batchTextByteCount, privacy: .public) \
            queueWaitMs=\(queueWait.milliseconds, privacy: .public) \
            sinkMs=\(self.lastPersistenceSinkDuration.milliseconds, privacy: .public) \
            pendingEvents=\(self.persistenceIngressTimes.count, privacy: .public) \
            pendingTextBytes=\(self.queuedPersistenceTextByteCount, privacy: .public) \
            oldestPendingMs=\((oldestPendingAge ?? .zero).milliseconds, privacy: .public) \
            highWaterEvents=\(self.persistenceHighWaterEventCount, privacy: .public) \
            highWaterTextBytes=\(self.persistenceHighWaterTextByteCount, privacy: .public)
            """
        )

        persistenceBatchTask = nil
        if !pendingPersistenceEvents.isEmpty {
            schedulePersistenceBatchIfNeeded()
        }
    }

    func finishPersistenceBatches() async {
        if let task = persistenceBatchTask {
            persistenceBatchGeneration &+= 1
            persistenceBatchTask = nil
            task.cancel()
        }
        if !pendingPersistenceEvents.isEmpty {
            await flushPersistenceBatch()
        }
    }

    private func recordPersistenceError(_ error: Error) {
        if firstPersistenceError == nil {
            firstPersistenceError = error
        }
    }

}
