import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {
    func apply(
        _ event: ChatTurnEvent,
        accumulator: ChatTurnAccumulator,
        updateLimiter: ChatStreamingUpdateLimiter
    ) {
        if event.terminalCompletion != nil { turnControl.toolActivity = nil }
        switch event {
        case let .started(turnID):
            turnControl.activeTurnID = turnID
            turnControl.noticeMessage = nil
            turnControl.mcpServersNeedingSignIn = []
            if turnControl.isStopRequested, let backendThreadID {
                Task { await service.interrupt(threadID: backendThreadID, turnID: turnID) }
            }
            processPendingInputIfPossible()
        case let .delta(itemID, text):
            markResponseAfterTools()
            if turnControl.toolActivity != nil { turnControl.toolActivity = nil }
            accumulator.appendResponseDelta(itemID: itemID, text: text)
            turnControl.publishStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .completed(itemID?, text):
            markResponseAfterTools()
            if turnControl.toolActivity != nil { turnControl.toolActivity = nil }
            accumulator.completeResponse(itemID: itemID, text: text)
            turnControl.completeStreamingOutput(itemID: itemID, using: updateLimiter)
        case .completed(itemID: nil, text: _), .interrupted:
            updateLimiter.submit(force: true)
            turnControl.activeOutputItemIDs.removeAll()
            turnControl.isAwaitingTurnOutput = false
            turnControl.activeTurnID = nil
        case let .reasoningDelta(itemID, summaryIndex, text):
            accumulator.appendReasoningDelta(itemID: itemID, summaryIndex: summaryIndex, text: text)
            turnControl.publishStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .reasoningCompleted(itemID, text):
            accumulator.completeReasoning(itemID: itemID, text: text)
            turnControl.completeStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .toolActivity(activity):
            turnControl.toolActivity = activity
            recordToolActivity(activity)
        case let .approvalRequested(request):
            updateLimiter.submit(force: true)
            if !approval.pendingApprovals.contains(where: { $0.id == request.id }) {
                approval.pendingApprovals.append(request)
                if approval.pendingApprovals.count == 1 {
                    approval.approvalDecisionReadyID = request.id
                }
            }
        case let .userInputRequested(request):
            approval.pendingUserInput = request
        case let .approvalResolved(id):
            approval.resolvePendingApproval(id)
            approval.resolvePendingUserInput(id)
        case let .failed(message):
            errorMessage = PiRuntimeError.turnFailed(message).localizedDescription
            updateLimiter.submit(force: true)
            turnControl.activeOutputItemIDs.removeAll()
            turnControl.isAwaitingTurnOutput = false
            turnControl.activeTurnID = nil
        case let .mcpSignInRequired(servers):
            turnControl.mcpServersNeedingSignIn = servers
        case let .notice(message, level):
            insertBeforeActiveResponse(ChatMessage(role: .notice(level), text: message))
        case .compactionStarted:
            turnControl.isCompacting = true
            insertBeforeActiveResponse(ChatMessage(role: .compaction(nil), text: "", runID: turnControl.activeTurnHandleID))
        case let .compactionEnded(compaction):
            endCompaction(compaction)
        }
    }

    /// The progress row becomes the result, or goes away when the compaction failed or was stopped.
    func endCompaction(_ compaction: ChatCompaction?) {
        turnControl.isCompacting = false
        guard let index = timeline.messages.lastIndex(where: { $0.role == .compaction(nil) }) else { return }
        if let compaction {
            timeline.messages[index] = ChatMessage(
                id: timeline.messages[index].id, role: .compaction(compaction), text: "", runID: timeline.messages[index].runID, timestamp: .now
            )
        } else {
            timeline.messages.remove(at: index)
        }
    }

    func insertBeforeActiveResponse(_ notice: ChatMessage) {
        if let index = timeline.messages.firstIndex(where: {
            $0.id == turnControl.activeResponseID && $0.text.isEmpty && $0.reasoning.isEmpty
        }) {
            timeline.messages.insert(notice, at: index)
        } else {
            timeline.messages.append(notice)
        }
    }

    /// `keepingSelection` is for following a run this view did not start: the model and effort stay as the user left them.
    func apply(_ thread: ChatThread, preservingPendingMessages: Bool = false, keepingSelection: Bool = false) {
        timeline.historySynchronizationGeneration += 1
        backendThreadID = thread.id
        parentThread = thread.parentThread
        intakeContext = thread.intakeContext
        isReadOnly = thread.isReadOnly
        title = thread.title
        if !preservingPendingMessages {
            timeline.messages = thread.messages
            timeline.lastLoadedItemSeq = thread.lastItemSeq
            timeline.earlierMessagesCursor = thread.earlierMessagesCursor
            timeline.earlierMessagesError = nil
        }
        guard !keepingSelection else { return }
        if let model = thread.model?.nilIfBlank {
            composer.selectedModelID = model
        }
        if let effort = thread.reasoningEffort?.nilIfBlank {
            composer.selectedEffort = effort
        }
    }

    func markResponseAfterTools() {
        guard let index = timeline.messages.firstIndex(where: { $0.id == turnControl.activeResponseID }) else { return }
        timeline.messages[index].endsWithToolActivity = false
    }

    func finalizeActiveResponseForCancellation() {
        guard let activeResponseID = turnControl.activeResponseID,
              let index = timeline.messages.firstIndex(where: { $0.id == activeResponseID }) else { return }
        timeline.messages[index].isStreaming = false
        if turnControl.activeTurnID == nil, !timeline.messages[index].hasResponseContent {
            timeline.messages.remove(at: index)
        }
    }

    func recordToolActivity(_ activity: ChatToolActivity) {
        let existing = activity.callID.flatMap { callID in
            timeline.messages.lastIndex { $0.runID == turnControl.activeTurnHandleID && $0.toolActivities.contains { $0.callID == callID } }
        }
        guard let index = existing ?? timeline.messages.lastIndex(where: { $0.role == .assistant && $0.runID == turnControl.activeTurnHandleID })
        else { return }
        timeline.messages[index].recordToolActivity(activity)
    }

    func reconcileFromRollout(
        preservingReasoningFrom responseID: String,
        submissionID: UUID
    ) async {
        guard let backendThreadID,
              let thread = try? await service.loadThread(id: backendThreadID)
        else { return }
        guard turnControl.activeSubmissionID == submissionID, !Task.isCancelled, !turnControl.isReleased else { return }
        let streamedReasoning = timeline.messages
            .first(where: { $0.id == responseID })?
            .reasoning
            .nilIfBlank
        var reconciledMessages = thread.messages
        if let streamedReasoning,
           let index = reconciledMessages.lastIndex(where: { $0.role == .assistant }),
           reconciledMessages[index].reasoning.nilIfBlank == nil {
            reconciledMessages[index].reasoning = streamedReasoning
        }
        var reconciledThread = thread
        reconciledThread.messages = reconciledMessages
        // Pi does not write handled commands or their notifications into its rollout.
        let hasNotices = timeline.messages.contains { if case .notice = $0.role { true } else { false } }
        apply(
            reconciledThread, preservingPendingMessages: hasNotices || thread.messages.count < timeline.messages.count,
            keepingSelection: turnControl.isFollowingRun
        )
        // Reconciliation observed this saved boundary even when notices or older messages keep the streamed projection.
        timeline.lastLoadedItemSeq = thread.lastItemSeq
    }
}
