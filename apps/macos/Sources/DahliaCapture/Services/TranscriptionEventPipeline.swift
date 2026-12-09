import DahliaFoundation
import Foundation
import os

/// 認識イベントを、欠落させない永続化レーンと負荷を制限した UI レーンへ分配する。
///
/// MainActor が描画で長時間占有されても、確定セグメントと翻訳の永続化は独立して進む。
/// preview は音源ごとに最新値だけを保持する。UI backlog は上限超過時に DB 再読込へ集約する。
package actor TranscriptionEventPipeline {
    package typealias UISink = @MainActor @Sendable ([TranscriptionEvent]) async -> Void
    package typealias EventObserver = @Sendable (TranscriptionEvent) async -> Void
    package typealias UIReloadSink = @MainActor @Sendable () async -> Void
    package typealias PersistenceSink = @Sendable ([TranscriptionEvent]) async throws -> Void
    package typealias PersistenceFlushSink = @Sendable () async throws -> Void
    package typealias PersistenceResetSink = @Sendable () async throws -> Void
    package typealias PersistenceBatchSleep = @Sendable () async throws -> Void

    package struct PersistenceMetricsSnapshot: Equatable, Sendable {
        package let waitingAdmissionCount: Int
        package let queuedEventCount: Int
        package let queuedTextByteCount: Int
        package let oldestEventAge: Duration?
        package let highWaterEventCount: Int
        package let highWaterTextByteCount: Int
        package let maximumQueueWait: Duration
        package let lastSinkDuration: Duration

        package init(
            waitingAdmissionCount: Int = 0,
            queuedEventCount: Int,
            queuedTextByteCount: Int,
            oldestEventAge: Duration? = nil,
            highWaterEventCount: Int,
            highWaterTextByteCount: Int,
            maximumQueueWait: Duration,
            lastSinkDuration: Duration
        ) {
            self.waitingAdmissionCount = waitingAdmissionCount
            self.queuedEventCount = queuedEventCount
            self.queuedTextByteCount = queuedTextByteCount
            self.oldestEventAge = oldestEventAge
            self.highWaterEventCount = highWaterEventCount
            self.highWaterTextByteCount = highWaterTextByteCount
            self.maximumQueueWait = maximumQueueWait
            self.lastSinkDuration = lastSinkDuration
        }
    }

    package static let maximumPendingUIEventCount = 300
    package static let maximumUIFinishWait: Duration = .seconds(2)
    static let maximumRetainedUIControlEventCount = 50
    static let maximumUIOperationWait: Duration = .seconds(30)

    struct PreviewKey: Hashable {
        package let sessionId: UUID?
        package let sourceLabel: String?

        package init(sessionId: UUID? = nil, sourceLabel: String? = nil) {
            self.sessionId = sessionId
            self.sourceLabel = sourceLabel
        }
    }

    enum UIControlKey: Hashable {
        case previewState(sessionId: UUID?, sourceLabel: String?)
        case previewTranslation(sessionId: UUID, segmentID: UUID)
        case failure(sessionId: UUID, sourceLabel: String?)
    }

    enum UIItem {
        case reloadableEvent(TranscriptionEvent)
        case control(UIControlKey)
        case preview(PreviewKey)
        case reloadRequired
        case barrier(UUID)
    }

    struct UIDelivery {
        package let events: [TranscriptionEvent]
        package let requiresReload: Bool
        package let barrierID: UUID?

        package init(events: [TranscriptionEvent], requiresReload: Bool, barrierID: UUID? = nil) {
            self.events = events
            self.requiresReload = requiresReload
            self.barrierID = barrierID
        }
    }

    struct QueuedPersistenceEvent {
        package let event: TranscriptionEvent
        package let enqueuedAt: ContinuousClock.Instant
        package let textByteCount: Int

        package init(event: TranscriptionEvent, enqueuedAt: ContinuousClock.Instant, textByteCount: Int) {
            self.event = event
            self.enqueuedAt = enqueuedAt
            self.textByteCount = textByteCount
        }
    }

    enum PersistenceItem {
        case event(QueuedPersistenceEvent)
        case flush(CheckedContinuation<Result<Void, Error>, Never>)
        case reset(CheckedContinuation<Result<Void, Error>, Never>)
        case scheduledFlush(UInt64)
        case capacityFlush
    }

    let uiSink: UISink
    private let eventObserver: EventObserver?
    let uiReloadSink: UIReloadSink
    let persistenceSink: PersistenceSink
    let persistenceFlushSink: PersistenceFlushSink
    let persistenceResetSink: PersistenceResetSink
    let persistenceBatchSleep: PersistenceBatchSleep
    let backlogLimits: TranscriptBacklogLimits
    var waitingAdmissions: [CheckedContinuation<Void, Never>] = []
    var admissionDrainWaiters: [CheckedContinuation<Void, Never>] = []
    var activeAdmissionCount = 0
    private let uiSignals: AsyncStream<Void>
    let uiSignalContinuation: AsyncStream<Void>.Continuation
    private let persistenceItems: AsyncStream<PersistenceItem>
    let persistenceContinuation: AsyncStream<PersistenceItem>.Continuation

    private var uiWorker: Task<Void, Never>?
    private var persistenceWorker: Task<Void, Never>?
    var isStarted = false
    var isAcceptingEvents = false
    var isPersistenceStreamOpen = false

    var uiItems: [UInt64: UIItem] = [:]
    var nextUISequence: UInt64 = 0
    var uiDequeueSequence: UInt64 = 0
    var latestPreviews: [PreviewKey: TranscriptionEvent] = [:]
    var previewSequences: [PreviewKey: UInt64] = [:]
    var latestControls: [UIControlKey: TranscriptionEvent] = [:]
    var controlSequences: [UIControlKey: UInt64] = [:]
    var uiBarriers: [UUID: CheckedContinuation<Void, Never>] = [:]
    var pendingUIEventCount = 0
    var isUILaneSuspended = false

    var needsDeferredUIReload = false
    var uiReloadRetryTask: Task<Void, Never>?
    var uiReloadRetryGeneration: UInt64 = 0
    var uiReloadRetryDelay: Duration = .milliseconds(250)

    var pendingPersistenceEvents: [QueuedPersistenceEvent] = []
    var persistenceBatchTask: Task<Void, Never>?
    var persistenceBatchGeneration: UInt64 = 0
    var firstPersistenceError: Error?
    var queuedPersistenceTextByteCount = 0
    var persistenceIngressTimes: [ContinuousClock.Instant] = []
    var persistenceHighWaterEventCount = 0
    var persistenceHighWaterTextByteCount = 0
    var maximumPersistenceQueueWait: Duration = .zero
    var lastPersistenceSinkDuration: Duration = .zero
    static let persistenceLogger = Logger(subsystem: "com.dahlia", category: "TranscriptPersistence")

    package init(
        uiSink: @escaping UISink,
        eventObserver: EventObserver? = nil,
        uiReloadSink: @escaping UIReloadSink = {},
        persistenceSink: @escaping PersistenceSink,
        persistenceFlushSink: @escaping PersistenceFlushSink = {},
        persistenceResetSink: @escaping PersistenceResetSink = {},
        backlogLimits: TranscriptBacklogLimits = .production,
        persistenceBatchSleep: @escaping PersistenceBatchSleep = {
            try await Task.sleep(for: .milliseconds(50))
        }
    ) {
        let uiPair = AsyncStream.makeStream(
            of: Void.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let persistencePair = AsyncStream.makeStream(
            of: PersistenceItem.self,
            bufferingPolicy: .unbounded
        )
        self.uiSink = uiSink
        self.eventObserver = eventObserver
        self.uiReloadSink = uiReloadSink
        self.persistenceSink = persistenceSink
        self.persistenceFlushSink = persistenceFlushSink
        self.persistenceResetSink = persistenceResetSink
        self.persistenceBatchSleep = persistenceBatchSleep
        self.backlogLimits = backlogLimits
        self.uiSignals = uiPair.stream
        self.uiSignalContinuation = uiPair.continuation
        self.persistenceItems = persistencePair.stream
        self.persistenceContinuation = persistencePair.continuation
    }

    package func start() {
        guard !isStarted else { return }
        isStarted = true
        isAcceptingEvents = true
        isPersistenceStreamOpen = true

        let uiSignals = uiSignals
        uiWorker = Task { [weak self] in
            for await _ in uiSignals {
                guard let self else { return }
                await self.drainUIEvents()
            }
            await self?.drainUIEvents()
        }

        let persistenceItems = persistenceItems
        persistenceWorker = Task { [weak self] in
            for await item in persistenceItems {
                guard let self else { return }
                await self.consumePersistenceItem(item)
            }
            await self?.finishPersistenceBatches()
        }
    }

    package func enqueue(_ event: TranscriptionEvent) async {
        guard isAcceptingEvents else { return }

        // Capacity waits only for durable work; a blocked UI or observer never gates admission.
        if event.requiresDurablePersistence {
            await admitDurablePersistenceEvent(event)
        }

        enqueueUIEvent(event)
        uiSignalContinuation.yield()

        // Observers receive every event even if the bounded UI projection later compacts it.
        await eventObserver?(event)
    }

    package func persistenceMetricsSnapshot() -> PersistenceMetricsSnapshot {
        PersistenceMetricsSnapshot(
            waitingAdmissionCount: activeAdmissionCount,
            queuedEventCount: persistenceIngressTimes.count,
            queuedTextByteCount: queuedPersistenceTextByteCount,
            oldestEventAge: persistenceIngressTimes.first.map { $0.duration(to: .now) },
            highWaterEventCount: persistenceHighWaterEventCount,
            highWaterTextByteCount: persistenceHighWaterTextByteCount,
            maximumQueueWait: maximumPersistenceQueueWait,
            lastSinkDuration: lastPersistenceSinkDuration
        )
    }

    /// この呼び出しより前の永続化イベントを保存してから、writer の追跡状態を直列にリセットする。
    package func resetPersistence() async throws {
        guard isAcceptingEvents else { return }
        let result = await withCheckedContinuation { continuation in
            persistenceContinuation.yield(.reset(continuation))
        }
        try result.get()
    }

    /// この呼び出しより前に enqueue された UI イベントが MainActor へ反映されるまで待つ。
    package func flushUI() async {
        guard isAcceptingEvents else { return }
        await withCheckedContinuation { continuation in
            let barrierID = UUID.v7()
            uiBarriers[barrierID] = continuation
            appendUIItem(.barrier(barrierID))
            uiSignalContinuation.yield()
        }
    }

    /// 以後のイベント受付を止め、両ストリームの worker が最後まで drain するのを待つ。
    package func finish() async throws {
        guard isStarted else { return }
        isAcceptingEvents = false
        if activeAdmissionCount > 0 {
            await withCheckedContinuation { admissionDrainWaiters.append($0) }
        }
        uiSignalContinuation.finish()

        let uiWorker = uiWorker
        let persistenceWorker = persistenceWorker
        self.uiWorker = nil
        self.persistenceWorker = nil
        let didFinishUI = await waitForUIWorker(uiWorker)
        if !didFinishUI {
            uiWorker?.cancel()
        }
        if !didFinishUI || isUILaneSuspended || uiDequeueSequence < nextUISequence {
            needsDeferredUIReload = true
        }
        resumeAllUIBarriers()

        cancelDeferredUIReloadRetry()
        isPersistenceStreamOpen = false
        persistenceContinuation.finish()
        await persistenceWorker?.value
        isStarted = false

        if let firstPersistenceError {
            throw firstPersistenceError
        }
    }

}

private extension TranscriptionEvent {
    package var requiresDurablePersistence: Bool {
        switch self {
        case .finalized, .translation:
            true
        case .preview, .clearPreview, .previewTranslation, .failure:
            false
        }
    }
}
