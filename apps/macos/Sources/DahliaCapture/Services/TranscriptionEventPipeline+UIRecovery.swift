import DahliaFoundation
import Foundation
import os

extension TranscriptionEventPipeline {
    func waitForUIWorker(_ worker: Task<Void, Never>?) async -> Bool {
        guard let worker else { return true }
        let pair = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        let completionTask = Task {
            await worker.value
            pair.continuation.yield(true)
        }
        let timeoutTask = Task {
            do {
                try await Task.sleep(for: Self.maximumUIFinishWait)
            } catch {
                return
            }
            pair.continuation.yield(false)
        }
        let didFinish = await pair.stream.first(where: { _ in true }) ?? false
        completionTask.cancel()
        timeoutTask.cancel()
        pair.continuation.finish()
        return didFinish
    }

    func deferUIReloadUntilPersistenceRecovers() {
        needsDeferredUIReload = true
        scheduleDeferredUIReloadRetryIfNeeded()
    }

    private func scheduleDeferredUIReloadRetryIfNeeded() {
        guard uiReloadRetryTask == nil, isStarted, needsDeferredUIReload else { return }
        uiReloadRetryGeneration &+= 1
        let generation = uiReloadRetryGeneration
        let delay = uiReloadRetryDelay
        uiReloadRetryDelay = min(uiReloadRetryDelay * 2, .seconds(30))
        uiReloadRetryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            await self?.retryDeferredUIReload(generation: generation)
        }
    }

    private func retryDeferredUIReload(generation: UInt64) async {
        guard generation == uiReloadRetryGeneration,
              needsDeferredUIReload,
              isStarted
        else { return }
        uiReloadRetryTask = nil

        let result = await flushPersistenceThroughCurrentPosition()
        guard generation == uiReloadRetryGeneration,
              needsDeferredUIReload,
              isStarted
        else { return }
        if case .success = result {
            await completeUIReload()
        } else {
            scheduleDeferredUIReloadRetryIfNeeded()
        }
    }

    private func completeUIReload() async {
        clearDeferredUIReloadState()
        let reloadSink = uiReloadSink
        let didComplete = await runBoundedUIOperation(barrierID: nil) {
            await reloadSink()
        }
        if !didComplete {
            isUILaneSuspended = true
        }
    }

    func clearDeferredUIReloadState() {
        needsDeferredUIReload = false
        uiReloadRetryDelay = .milliseconds(250)
        cancelDeferredUIReloadRetry()
    }

    func cancelDeferredUIReloadRetry() {
        uiReloadRetryGeneration &+= 1
        uiReloadRetryTask?.cancel()
        uiReloadRetryTask = nil
    }

    /// pipeline 終了後に persistence service の stop が回復した場合、UI 再読込だけを非同期に再開する。
    package func notifyPersistenceRecoveredAfterFinish() {
        guard needsDeferredUIReload else { return }
        clearDeferredUIReloadState()
        let reloadSink = uiReloadSink
        Task { @MainActor in
            await reloadSink()
        }
    }

    func runBoundedUIOperation(
        barrierID: UUID?,
        _ operation: @escaping @MainActor @Sendable () async -> Void
    ) async -> Bool {
        let pair = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingNewest(1))
        let operationTask = Task { @MainActor [weak self] in
            await operation()
            pair.continuation.yield(true)
            await self?.uiOperationCompleted(barrierID: barrierID)
        }
        let timeoutTask = Task {
            do {
                try await Task.sleep(for: Self.maximumUIOperationWait)
            } catch {
                return
            }
            pair.continuation.yield(false)
        }
        let didComplete = await pair.stream.first(where: { _ in true }) ?? false
        timeoutTask.cancel()
        pair.continuation.finish()
        if !didComplete {
            operationTask.cancel()
        }
        return didComplete
    }

    private func uiOperationCompleted(barrierID: UUID?) {
        resumeUIBarrier(barrierID)
        guard isUILaneSuspended else { return }
        isUILaneSuspended = false
        if isAcceptingEvents {
            uiSignalContinuation.yield()
        }
    }

    func resumeUIBarrier(_ barrierID: UUID?) {
        guard let barrierID,
              let continuation = uiBarriers.removeValue(forKey: barrierID)
        else { return }
        continuation.resume()
    }

    func resumeAllUIBarriers() {
        let continuations = uiBarriers.values
        uiBarriers.removeAll()
        continuations.forEach { $0.resume() }
    }

}
