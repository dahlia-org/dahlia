import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionModel {

    func processPendingInputIfPossible() {
        guard !isReleased,
              isBoundToCurrentAccount,
              !isTurnCleanupPending,
              steerTask == nil,
              canDispatchPendingInputs else { return }
        if isGenerating {
            startSteeringPendingInputIfPossible()
        } else if !isQueuePaused, !pendingManualInputs.isEmpty {
            guard pendingManualInputs[0].id != editingPendingInputID else { return }
            if let message = compactImageValidationMessage(text: pendingManualInputs[0].text, hasImages: !pendingManualInputs[0].images.isEmpty) {
                noticeMessage = message
                return
            }
            guard pendingManualInputs[0].images.isEmpty || selectedModelSupportsImages else {
                noticeMessage = L10n.chatModelDoesNotSupportImages
                return
            }
            let submission = pendingManualInputs.removeFirst()
            submitManualSubmission(submission, fromQueue: true)
        }
    }

    func startSteeringPendingInputIfPossible() {
        guard let backendThreadID,
              let activeTurnID,
              let input = nextPendingSteerInput() else { return }
        activeSteeringManualSubmission = input
        steerTask = Task { [weak self] in
            await self?.steer(
                input,
                threadID: backendThreadID,
                turnID: activeTurnID

            )
        }
    }

    func nextPendingSteerInput() -> ChatManualSubmission? {
        // A steer would reach the session `/clear` is about to leave; the input waits to start the new one.
        guard canDispatchPendingInputs, !activeTurnIsCommand, !startsFreshSession,
              let index = pendingManualInputs.firstIndex(where: {
                  $0.deliveryMode == .steer && !$0.startsFreshSession && canPromotePendingInput($0)
              }),
              pendingManualInputs[index].id != editingPendingInputID,
              !isQueuePaused else { return nil }
        let submission = pendingManualInputs[index]
        guard !submission.text.hasPrefix("/"),
              submission.images.isEmpty || activeTurnSupportsImages == true else { return nil }
        return pendingManualInputs.remove(at: index)
    }

    var pendingCommand: ChatManualSubmission? {
        pendingManualInputs.first { $0.text.hasPrefix("/") }
    }

    func cancelPendingCommand(_ command: ChatManualSubmission) {
        removePendingInput(id: command.id)
    }

    func steer(
        _ input: ChatManualSubmission,
        threadID: String,
        turnID: String

    ) async {
        defer {
            steerTask = nil
            activeSteeringManualSubmission = nil
            processPendingInputIfPossible()
            notifyGenerationCompletionIfIdle()
        }
        do {
            let text = input.text
            let images = input.images
            let context = try await resolveContext(if: input.includesCurrentContext)
            guard !Task.isCancelled,
                  !isQueuePaused,
                  isGenerating,
                  let submissionID = activeSubmissionID,
                  activeTurnID == turnID,
                  backendThreadID == threadID else {
                requeue(input)
                return
            }

            let inputs = makeAgentInputs(
                text: text,
                context: context,
                images: images
            )
            let outputGeneration = turnOutputGeneration
            try await service.steer(threadID: threadID, turnID: turnID, inputs: inputs)
            await completeSuccessfulSteer(
                input,
                context: context,
                state: ChatSteerCompletionState(
                    submissionID: submissionID,
                    threadID: threadID,
                    turnID: turnID,
                    outputGeneration: outputGeneration
                )
            )
        } catch is CancellationError {
            requeue(input)
        } catch {
            await handleSteerFailure(
                error,
                input: input,
                turnID: turnID

            )
        }
    }

    func handleSteerFailure(
        _ error: any Error,
        input: ChatManualSubmission,
        turnID: String

    ) async {
        if let serverError = error as? PiRuntimeError,
           serverError.isNoActiveTurnToSteer,
           isGenerating,
           activeTurnID == turnID {
            requeue(input)
            await reloadCompletedTurnAndRestart(turnID: turnID)
        } else if !isGenerating || activeTurnID != turnID {
            requeue(input)
        } else {
            errorMessage = error.localizedDescription
            recordFailedManualSubmission(input)
        }
    }

    func reloadCompletedTurnAndRestart(turnID: String) async {
        guard let backendThreadID,
              let thread = try? await service.loadThread(id: backendThreadID),
              isGenerating,
              activeTurnID == turnID else { return }
        apply(thread)
        activeTurnID = nil
        turnTask?.cancel()
        finalizeActiveResponseForCancellation()
        finishGeneration(submissionID: activeSubmissionID)
    }

    func applySuccessfulSteer(_ submission: ChatManualSubmission, context: ChatContext?, awaitsOutput: Bool) async {
        if submission.clearsComposerOnDelivery { clearComposer(ifMatching: submission.composerSnapshot) }
        messages.append(ChatMessage(
            role: .user,
            text: submission.text,
            context: context,
            images: submission.images,
            isSteer: true,
            runID: activeTurnHandleID,
            timestamp: .now
        ))
        if awaitsOutput { isAwaitingTurnOutput = true }
    }

    func requeue(_ input: ChatManualSubmission) {
        guard !isReleased else { return }
        pendingManualInputs.insert(input, at: 0)
    }

}
