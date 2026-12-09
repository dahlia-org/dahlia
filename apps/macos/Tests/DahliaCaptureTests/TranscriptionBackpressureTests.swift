import DahliaCapture
import DahliaFoundation
import Foundation

#if canImport(Testing)
    import Testing

    @Suite(.timeLimit(.minutes(1)))
    struct TranscriptionBackpressureTests {
        @Test(arguments: [false, true])
        func fullIngressWaitsForPersistenceThenDrainsWithoutLoss(useByteLimit: Bool) async throws {
            let sink = BlockedPersistenceSink()
            let limits = TranscriptBacklogLimits(maximumEventCount: useByteLimit ? 100 : 2, maximumTextByteCount: useByteLimit ? 8 : 1000)
            let pipeline = TranscriptionEventPipeline(
                uiSink: { _ in }, persistenceSink: { await sink.persist($0) }, backlogLimits: limits
            )
            await pipeline.start()
            let events = (0 ..< 3).map { _ in
                TranscriptionEvent.finalized(TranscriptSegment(startTime: .now, text: "text", isConfirmed: true))
            }
            await pipeline.enqueue(events[0])
            await pipeline.enqueue(events[1])
            let third = Task { await pipeline.enqueue(events[2]) }
            let waiting = await waitUntil { await pipeline.persistenceMetricsSnapshot().waitingAdmissionCount == 1 }
            #expect(waiting)
            let full = await pipeline.persistenceMetricsSnapshot()
            #expect(full.queuedEventCount == 2)
            #expect(full.queuedTextByteCount == 8)
            await sink.release()
            await third.value
            try await pipeline.finish()
            #expect(await sink.snapshot() == events)
            let drained = await pipeline.persistenceMetricsSnapshot()
            #expect(drained.queuedEventCount == 0)
            #expect(drained.waitingAdmissionCount == 0)
            #expect(drained.highWaterEventCount <= 2)
        }

        @Test
        func finishWaitsForAnAdmissionAlreadyInProgress() async throws {
            let sink = BlockedPersistenceSink()
            let pipeline = TranscriptionEventPipeline(
                uiSink: { _ in }, persistenceSink: { await sink.persist($0) },
                backlogLimits: .init(maximumEventCount: 1, maximumTextByteCount: 1)
            )
            await pipeline.start()
            let oversized = TranscriptionEvent.finalized(TranscriptSegment(startTime: .now, text: "oversized", isConfirmed: true))
            await pipeline.enqueue(oversized)
            let pending = Task { await pipeline.enqueue(oversized) }
            #expect(await waitUntil { await pipeline.persistenceMetricsSnapshot().waitingAdmissionCount == 1 })
            let finishing = Task { try await pipeline.finish() }
            await sink.release()
            await pending.value
            try await finishing.value
            #expect(await sink.snapshot() == [oversized, oversized])
        }

        private func waitUntil(_ predicate: () async -> Bool) async -> Bool {
            let deadline = ContinuousClock.now + .seconds(5)
            while ContinuousClock.now < deadline {
                if await predicate() { return true }
                try? await Task.sleep(for: .milliseconds(1))
            }
            return await predicate()
        }
    }

    private actor BlockedPersistenceSink {
        private var events: [TranscriptionEvent] = []
        private var isReleased = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func persist(_ batch: [TranscriptionEvent]) async {
            if !isReleased { await withCheckedContinuation { waiters.append($0) } }
            events.append(contentsOf: batch)
        }

        func release() {
            isReleased = true
            let waiting = waiters
            waiters.removeAll()
            waiting.forEach { $0.resume() }
        }

        func snapshot() -> [TranscriptionEvent] { events }
    }
#endif
