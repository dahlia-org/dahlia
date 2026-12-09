import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func apply(
        _ event: ChatTurnEvent,
        accumulator: ChatTurnAccumulator,
        updateLimiter: ChatStreamingUpdateLimiter
    ) {
        if event.terminalCompletion != nil { toolActivity = nil }
        switch event {
        case let .started(turnID):
            activeTurnID = turnID
            noticeMessage = nil
            mcpServersNeedingSignIn = []
            if isStopRequested, let backendThreadID {
                Task { await service.interrupt(threadID: backendThreadID, turnID: turnID) }
            }
            processPendingInputIfPossible()
        case let .delta(itemID, text):
            markResponseAfterTools()
            if toolActivity != nil { toolActivity = nil }
            accumulator.appendResponseDelta(itemID: itemID, text: text)
            publishStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .completed(itemID?, text):
            markResponseAfterTools()
            if toolActivity != nil { toolActivity = nil }
            accumulator.completeResponse(itemID: itemID, text: text)
            completeStreamingOutput(itemID: itemID, using: updateLimiter)
        case .completed(itemID: nil, text: _), .interrupted:
            updateLimiter.submit(force: true)
            activeOutputItemIDs.removeAll()
            isAwaitingTurnOutput = false
            activeTurnID = nil
        case let .reasoningDelta(itemID, summaryIndex, text):
            accumulator.appendReasoningDelta(itemID: itemID, summaryIndex: summaryIndex, text: text)
            publishStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .reasoningCompleted(itemID, text):
            accumulator.completeReasoning(itemID: itemID, text: text)
            completeStreamingOutput(itemID: itemID, using: updateLimiter)
        case let .toolActivity(activity):
            toolActivity = activity
            recordToolActivity(activity)
        case let .approvalRequested(request):
            updateLimiter.submit(force: true)
            if !pendingApprovals.contains(where: { $0.id == request.id }) {
                pendingApprovals.append(request)
                if pendingApprovals.count == 1 {
                    approvalDecisionReadyID = request.id
                }
            }
        case let .userInputRequested(request):
            pendingUserInput = request
        case let .approvalResolved(id):
            resolvePendingApproval(id)
            resolvePendingUserInput(id)
        case let .failed(message):
            errorMessage = PiRuntimeError.turnFailed(message).localizedDescription
            updateLimiter.submit(force: true)
            activeOutputItemIDs.removeAll()
            isAwaitingTurnOutput = false
            activeTurnID = nil
        case let .mcpSignInRequired(servers):
            mcpServersNeedingSignIn = servers
        case let .notice(message, level):
            insertBeforeActiveResponse(ChatMessage(role: .notice(level), text: message))
        case .compactionStarted:
            isCompacting = true
            insertBeforeActiveResponse(ChatMessage(role: .compaction(nil), text: "", runID: activeTurnHandleID))
        case let .compactionEnded(compaction):
            endCompaction(compaction)
        }
    }

    /// The progress row becomes the result, or goes away when the compaction failed or was stopped.
    func endCompaction(_ compaction: ChatCompaction?) {
        isCompacting = false
        guard let index = messages.lastIndex(where: { $0.role == .compaction(nil) }) else { return }
        if let compaction {
            messages[index] = ChatMessage(
                id: messages[index].id, role: .compaction(compaction), text: "", runID: messages[index].runID, timestamp: .now
            )
        } else {
            messages.remove(at: index)
        }
    }

    func insertBeforeActiveResponse(_ notice: ChatMessage) {
        if let index = messages.firstIndex(where: {
            $0.id == activeResponseID && $0.text.isEmpty && $0.reasoning.isEmpty
        }) {
            messages.insert(notice, at: index)
        } else {
            messages.append(notice)
        }
    }

    /// `keepingSelection` is for following a run this view did not start: the model and effort stay as the user left them.
    func apply(_ thread: ChatThread, preservingPendingMessages: Bool = false, keepingSelection: Bool = false) {
        historySynchronizationGeneration += 1
        backendThreadID = thread.id
        parentThread = thread.parentThread
        intakeContext = thread.intakeContext
        isReadOnly = thread.isReadOnly
        title = thread.title
        if !preservingPendingMessages {
            messages = thread.messages
            lastLoadedItemSeq = thread.lastItemSeq
            earlierMessagesCursor = thread.earlierMessagesCursor
            earlierMessagesError = nil
        }
        guard !keepingSelection else { return }
        if let model = thread.model?.nilIfBlank {
            selectedModelID = model
        }
        if let effort = thread.reasoningEffort?.nilIfBlank {
            selectedEffort = effort
        }
    }

    func markResponseAfterTools() {
        guard let index = messages.firstIndex(where: { $0.id == activeResponseID }) else { return }
        messages[index].endsWithToolActivity = false
    }

    func completeTurnResponse(responseID: String, accumulator: ChatTurnAccumulator) {
        guard let index = messages.firstIndex(where: { $0.id == responseID }) else { return }
        messages[index].isStreaming = false
        // Saved responses are stamped when they end; the collapsed steps measure up to this.
        messages[index].timestamp = .now
        if !messages[index].hasResponseContent {
            messages.remove(at: index)
        } else if !messages[index].endsWithToolActivity, accumulator.responseParts.count > 1 {
            let steps = ChatMessage(
                id: responseID + "-steps", role: .assistant,
                text: accumulator.responseParts.dropLast().joined(separator: "\n\n"),
                runID: messages[index].runID
            )
            messages[index].text = accumulator.responseParts.last ?? ""
            messages.insert(steps, at: index)
        }
    }

    func finalizeActiveResponseForCancellation() {
        guard let activeResponseID,
              let index = messages.firstIndex(where: { $0.id == activeResponseID }) else { return }
        messages[index].isStreaming = false
        if activeTurnID == nil, !messages[index].hasResponseContent {
            messages.remove(at: index)
        }
    }

    func updateTurnResponse(id: String, from accumulator: ChatTurnAccumulator) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        ApplicationDiagnostics.measure(.chat) { applyTurnResponse(at: index, from: accumulator) }
    }

    func applyTurnResponse(at index: Int, from accumulator: ChatTurnAccumulator) {
        let responseText = accumulator.responseText
        let reasoningText = accumulator.reasoningText
        if messages[index].text != responseText {
            messages[index].text = responseText
        }
        if messages[index].reasoning != reasoningText {
            messages[index].reasoning = reasoningText
        }
    }

    func recordToolActivity(_ activity: ChatToolActivity) {
        let existing = activity.callID.flatMap { callID in
            messages.lastIndex { $0.runID == activeTurnHandleID && $0.toolActivities.contains { $0.callID == callID } }
        }
        guard let index = existing ?? messages.lastIndex(where: { $0.role == .assistant && $0.runID == activeTurnHandleID }) else { return }
        messages[index].recordToolActivity(activity)
    }

    func reconcileFromRollout(
        preservingReasoningFrom responseID: String,
        submissionID: UUID
    ) async {
        guard let backendThreadID,
              let thread = try? await service.loadThread(id: backendThreadID)
        else { return }
        guard activeSubmissionID == submissionID, !Task.isCancelled, !isReleased else { return }
        let streamedReasoning = messages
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
        let hasNotices = messages.contains { if case .notice = $0.role { true } else { false } }
        apply(
            reconciledThread, preservingPendingMessages: hasNotices || thread.messages.count < messages.count, keepingSelection: isFollowingRun
        )
        // Reconciliation observed this saved boundary even when notices or older messages keep the streamed projection.
        lastLoadedItemSeq = thread.lastItemSeq
    }
}
