import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatCoordinator {
    func observeSettledThreads(in store: ChatThreadStore) async {
        let accountID = dockedSession.accountID
        var previousRevision: Int64?
        do {
            for try await counts in store.shelfChanges(accountID: accountID) {
                guard !Task.isCancelled, dockedSession.accountID == accountID else { return }
                if previousRevision != counts.revision {
                    previousRevision = counts.revision
                    await refreshHistory()
                } else {
                    (activeCount, settledCount) = (counts.active, counts.settled)
                }
            }
        } catch {
            if !Task.isCancelled { historyError = error.localizedDescription }
        }
    }

    func refreshHistory() async {
        isHistoryStale = false
        historyGeneration += 1
        let generation = historyGeneration
        history = []
        historyCursor = nil
        isLoadingHistory = false
        settledHistory = []
        settledCursor = nil
        isLoadingSettled = false
        await loadMoreHistory(generation: generation)
        await loadMoreSettled(generation: generation)
    }

    func loadMoreSettled() async {
        await loadMoreSettled(generation: historyGeneration)
    }

    private func loadMoreSettled(generation: Int) async {
        guard generation == historyGeneration, !isLoadingSettled, dockedSession.isBoundToCurrentAccount else { return }
        isLoadingSettled = true
        defer {
            if generation == historyGeneration { isLoadingSettled = false }
        }
        let accountID = dockedSession.accountID
        do {
            let page = try await service.listSettledThreads(cursor: settledCursor)
            let counts = try await service.threadCounts()
            guard generation == historyGeneration, dockedSession.isBoundToCurrentAccount,
                  dockedSession.accountID == accountID else { return }
            settledHistory += page.threads.filter { item in !settledHistory.contains { $0.id == item.id } }
            settledCursor = page.nextCursor
            (activeCount, settledCount) = counts
        } catch {
            if generation == historyGeneration, !(error is CancellationError) { historyError = error.localizedDescription }
        }
    }

    func setSettled(_ threads: [ChatThreadSummary], _ settled: Bool) async {
        var busyCount = 0
        do {
            for thread in threads {
                do {
                    try await service.setThreadSettled(id: thread.id, settled: settled)
                } catch ChatThreadStore.SettleError.threadBusy {
                    busyCount += 1
                }
            }
            await refreshHistory()
            if busyCount > 0, busyCount == threads.count, historyError == nil {
                historyError = L10n.chatCannotSettleActiveThread
            }
        } catch {
            await refreshHistory()
            historyError = error.localizedDescription
        }
    }

    func loadMoreHistory() async {
        await loadMoreHistory(generation: historyGeneration)
    }

    private func loadMoreHistory(generation: Int) async {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        historyError = nil
        defer {
            if generation == historyGeneration {
                isLoadingHistory = false
            }
        }
        do {
            guard dockedSession.isBoundToCurrentAccount else { return }
            let accountID = dockedSession.accountID
            let page = try await service.listThreads(cursor: historyCursor)
            guard generation == historyGeneration,
                  dockedSession.isBoundToCurrentAccount,
                  dockedSession.accountID == accountID else { return }
            history.append(contentsOf: page.threads.filter { item in
                !history.contains(where: { $0.id == item.id })
            })
            history = ChatThreadSummary.treeOrder(history)
            historyCursor = page.nextCursor
        } catch {
            // A refresh cancelled while Pi was still starting is not a failure; the next refresh loads the list.
            guard generation == historyGeneration, !(error is CancellationError) else { return }
            historyError = error.localizedDescription
        }
    }

}
