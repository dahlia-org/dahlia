import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    /// Queues one run that hands a chat the new speech and screenshots of the meeting it follows. It waits behind a
    /// turn already in the thread and runs under Auto review, or the thread's stricter choice, at low effort for speed.
    func queueTranscriptRun(threadID: String, input: String, delivery: LiveCanvasTranscript.Delivery = .init()) throws -> UUID {
        guard !delivery.isCancelled else { throw CancellationError() }
        let thread = try history().thread(id: threadID, accountID: AppAccount.key)
        let id = UUID.v7()
        var run = ChatRunRecord(
            id: id, threadID: threadID, rootRunID: id, status: "queued", input: input, model: thread.model,
            effort: "low", approvalMethod: ChatApprovalMethod.autoReview.rawValue, createdAt: .now
        )
        run.origin = LiveCanvasTranscript.origin
        _ = try history().enqueueRun(run)
        transcriptDeliveries[id] = delivery
        Task { await scheduleRuns(accountID: AppAccount.key) }
        return id
    }

    func runStatus(_ id: UUID) -> String? {
        guard let run = historyRead("chatRunStatus", { try history().run(id: id) }) else { return nil }
        return run.stoppedByUser ? "interrupted" : run.status
    }

    func withdrawTranscriptRuns(_ delivery: LiveCanvasTranscript.Delivery) {
        delivery.cancel()
        for (id, source) in transcriptDeliveries where source === delivery {
            do {
                if try history().run(id: id)?.status == "queued" {
                    try history().interruptQueuedRun(id)
                    transcriptDeliveries[id] = nil
                }
            } catch {
                // Retain the cancelled delivery so a later scheduler cannot execute the queued input.
                adapters.reportError(error, "chatTranscriptWithdrawal")
            }
        }
        publishStates()
    }
}
