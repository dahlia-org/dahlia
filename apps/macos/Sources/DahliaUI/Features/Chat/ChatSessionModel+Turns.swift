import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {
    func runTurn(
        text: String?,
        images: [ChatImageAttachment] = [],
        context: ChatContext?,
        includesCurrentContext: Bool,
        meetingTarget: ChatMeetingTarget?,
        responseID: String,
        approvalMethod: ChatApprovalMethod,
        submissionID: UUID
    ) async -> Bool {
        let accumulator = ChatTurnAccumulator()
        let updateLimiter = ChatStreamingUpdateLimiter(
            minimumInterval: streamingUpdateInterval
        ) { [weak self, accumulator] in
            self?.updateTurnResponse(id: responseID, from: accumulator)
        }
        do {
            let backendThreadID = try await prepareTurnThread(text: text, images: images, submissionID: submissionID)

            guard images.isEmpty || selectedModelSupportsImages else {
                noticeMessage = L10n.chatModelDoesNotSupportImages
                recordFailedSubmission(
                    text: text,
                    images: images,
                    includesCurrentContext: includesCurrentContext,
                    meetingTarget: meetingTarget
                )
                return false
            }
            activeTurnSupportsImages = selectedModelSupportsImages
            activeTurnIsCommand = text?.hasPrefix("/") == true
            let inputs = makeAgentInputs(
                text: text,
                context: context,
                images: images
            )
            let startsFreshSession = preparingSubmission?.input.startsFreshSession == true
            let turn = try await beginPreparedTurn(
                threadID: backendThreadID, inputs: inputs, approvalMethod: approvalMethod,
                startsFreshSession: startsFreshSession, submissionID: submissionID
            )

            let submission = ChatManualSubmission(
                text: text ?? "",
                images: images,
                includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            )
            commitTurnProjection(submission, context: context, turnID: turn.id, responseID: responseID, startsFreshSession: startsFreshSession)
            try ensureSubmissionCanContinue(submissionID)
            let turnCompleted = try await consumeTurnEventsRecoveringMissingThread(
                turn,
                retry: MissingThreadRetry(
                    threadID: backendThreadID,
                    inputs: inputs,
                    model: selectedModelID.nilIfBlank,
                    effort: selectedEffort,
                    approvalMethod: approvalMethod
                ),
                accumulator: accumulator,
                updateLimiter: updateLimiter,
                submissionID: submissionID

            )
            await finishConsumedTurn(
                turnCompleted,
                responseID: responseID,
                accumulator: accumulator,
                updateLimiter: updateLimiter,
                submissionID: submissionID,
                submission: submission,
                text: text
            )

            return turnCompleted
        } catch is CancellationError {
            updateLimiter.submit(force: true)
            completeTurnResponse(responseID: responseID, accumulator: accumulator)
            return false
        } catch {
            guard activeSubmissionID == submissionID else { return false }
            errorMessage = error.localizedDescription
            recordFailedSubmission(
                text: text,
                images: images,
                includesCurrentContext: includesCurrentContext,
                meetingTarget: meetingTarget
            )
            updateLimiter.submit(force: true)
            completeTurnResponse(responseID: responseID, accumulator: accumulator)
            return false
        }
    }

    private func beginPreparedTurn(
        threadID: String,
        inputs: [AgentInput],
        approvalMethod: ChatApprovalMethod,
        startsFreshSession: Bool,
        submissionID: UUID
    ) async throws -> ChatTurnHandle {
        let turn: ChatTurnHandle
        do {
            turn = try await requestTurnHandle(
                threadID: threadID,
                inputs: inputs,
                model: selectedModelID.nilIfBlank,
                effort: selectedEffort,
                approvalMethod: approvalMethod,
                startsFreshSession: startsFreshSession
            )
        } catch let error as ChatFreshSessionCommittedError {
            consumePreparingFreshSession()
            throw error.underlyingError
        }
        consumePreparingFreshSession()
        preparingSubmission = nil
        applyEffectiveApprovalMethod(turn.approvalMethod ?? approvalMethod, requested: approvalMethod)
        do {
            try ensureSubmissionCanContinue(submissionID)
        } catch {
            if !isReleased || isStopRequested {
                await service.stopTurn(turn.id)
            }
            throw error
        }
        activeTurnHandleID = turn.id
        return turn
    }

    private func commitTurnProjection(
        _ submission: ChatManualSubmission, context: ChatContext?, turnID: UUID, responseID: String, startsFreshSession: Bool
    ) {
        lastSubmittedText = submission.text
        lastManualSubmission = submission
        var userMessage = ChatMessage(
            id: preparingUserMessage?.id ?? UUID.v7().uuidString,
            role: .user,
            text: submission.text,
            context: context,
            images: submission.images,
            runID: turnID,
            timestamp: preparingUserMessage?.timestamp ?? .now
        )
        userMessage.startsFreshSession = startsFreshSession
        messages.append(userMessage)
        preparingUserMessage = nil

        messages.append(ChatMessage(
            id: responseID,
            role: .assistant,
            text: "",
            isStreaming: true,
            runID: activeTurnHandleID,
            timestamp: .now
        ))
        activeResponseID = responseID
        isAwaitingTurnOutput = true
        isPreparingTurn = false
        preparingManualComposerSnapshot = nil
    }

    func consumeTurnEvents(
        _ stream: AsyncThrowingStream<ChatTurnEvent, any Error>,
        accumulator: ChatTurnAccumulator,
        updateLimiter: ChatStreamingUpdateLimiter,
        submissionID: UUID

    ) async throws -> Bool {
        var eventsSinceYield = 0
        do {
            for try await event in stream {
                try ensureSubmissionCanContinue(submissionID)
                apply(event, accumulator: accumulator, updateLimiter: updateLimiter)
                if let completedSuccessfully = event.terminalCompletion {
                    return completedSuccessfully
                }
                eventsSinceYield += 1
                if eventsSinceYield == Self.maximumEventsBetweenYields {
                    eventsSinceYield = 0
                    await Task.yield()
                }
            }
        } catch is ChatTurnBroadcast.ReaderOverflow {
            try ensureSubmissionCanContinue(submissionID)
            lostRunEvents = true
            // The service still owns the run. Recover its projection without offering to resend the input.
        }
        return false
    }

    private func finishConsumedTurn(
        _ turnCompleted: Bool,
        responseID: String,
        accumulator: ChatTurnAccumulator,
        updateLimiter: ChatStreamingUpdateLimiter,
        submissionID: UUID,
        submission: ChatManualSubmission,
        text: String?
    ) async {
        updateLimiter.submit(force: true)
        completeTurnResponse(responseID: responseID, accumulator: accumulator)
        if turnCompleted {
            isFinalizingTurn = true
            await reconcileFromRollout(
                preservingReasoningFrom: responseID,
                submissionID: submissionID
            )
        } else if !isStopRequested,
                  errorMessage != nil {
            recordFailedSubmission(
                text: text,
                images: submission.images,
                includesCurrentContext: submission.includesCurrentContext,
                meetingTarget: submission.meetingTarget
            )
        }
    }

    private func prepareTurnThread(text: String?, images: [ChatImageAttachment], submissionID: UUID) async throws -> String {
        await prepare()
        try ensureSubmissionCanContinue(submissionID)
        let threadID = try await ensureBackendThread(
            text: text,
            images: images,
            submissionID: submissionID
        )
        try await ensureThreadLease(threadID)
        try ensureSubmissionCanContinue(submissionID)

        return threadID
    }

}
