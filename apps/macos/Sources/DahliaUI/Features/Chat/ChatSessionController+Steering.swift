import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension ChatSessionController {

    func processPendingInputIfPossible() {
        guard !turnControl.isReleased,
              isBoundToCurrentAccount,
              !turnControl.isTurnCleanupPending,
              turnControl.steerTask == nil,
              canDispatchPendingInputs else { return }
        if turnControl.isGenerating {
            startSteeringPendingInputIfPossible()
        } else if !turnControl.isQueuePaused, !turnControl.pendingManualInputs.isEmpty {
            guard turnControl.pendingManualInputs[0].id != composer.editingPendingInputID else { return }
            if let message = compactImageValidationMessage(
                text: turnControl.pendingManualInputs[0].text,
                hasImages: !turnControl.pendingManualInputs[0].images.isEmpty
            ) {
                turnControl.noticeMessage = message
                return
            }
            guard turnControl.pendingManualInputs[0].images.isEmpty || composer.selectedModelSupportsImages else {
                turnControl.noticeMessage = L10n.chatModelDoesNotSupportImages
                return
            }
            let submission = turnControl.pendingManualInputs.removeFirst()
            submitManualSubmission(submission, fromQueue: true)
        }
    }

    func startSteeringPendingInputIfPossible() {
        guard let backendThreadID,
              let activeTurnID = turnControl.activeTurnID,
              let input = nextPendingSteerInput() else { return }
        turnControl.activeSteeringManualSubmission = input
        turnControl.steerTask = Task { [weak self] in
            await self?.steer(
                input,
                threadID: backendThreadID,
                turnID: activeTurnID

            )
        }
    }

    func nextPendingSteerInput() -> ChatManualSubmission? {
        // A steer would reach the session `/clear` is about to leave; the input waits to start the new one.
        guard canDispatchPendingInputs, !turnControl.activeTurnDefersSteering, !composer.startsFreshSession,
              let index = turnControl.pendingManualInputs.firstIndex(where: {
                  $0.deliveryMode == .steer && !$0.startsFreshSession && canPromotePendingInput($0)
              }),
              turnControl.pendingManualInputs[index].id != composer.editingPendingInputID,
              !turnControl.isQueuePaused else { return nil }
        let submission = turnControl.pendingManualInputs[index]
        guard !submission.text.hasPrefix("/"),
              submission.images.isEmpty || turnControl.activeTurnSupportsImages == true else { return nil }
        return turnControl.pendingManualInputs.remove(at: index)
    }

    var pendingCommand: ChatManualSubmission? {
        turnControl.pendingManualInputs.first { $0.text.hasPrefix("/") }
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
            turnControl.steerTask = nil
            turnControl.activeSteeringManualSubmission = nil
            processPendingInputIfPossible()
            notifyGenerationCompletionIfIdle()
        }
        do {
            let text = input.text
            let images = input.images
            let context = try await resolveContext(if: input.includesCurrentContext)
            guard !Task.isCancelled,
                  !turnControl.isQueuePaused,
                  turnControl.isGenerating,
                  let submissionID = turnControl.activeSubmissionID,
                  turnControl.activeTurnID == turnID,
                  backendThreadID == threadID else {
                requeue(input)
                return
            }

            let inputs = makeAgentInputs(
                text: text,
                context: context,
                images: images
            )
            let outputGeneration = turnControl.turnOutputGeneration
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
           turnControl.isGenerating,
           turnControl.activeTurnID == turnID {
            requeue(input)
            await reloadCompletedTurnAndRestart(turnID: turnID)
        } else if !turnControl.isGenerating || turnControl.activeTurnID != turnID {
            requeue(input)
        } else {
            errorMessage = error.localizedDescription
            recordFailedManualSubmission(input)
        }
    }

    func reloadCompletedTurnAndRestart(turnID: String) async {
        guard let backendThreadID,
              let thread = try? await service.loadThread(id: backendThreadID),
              turnControl.isGenerating,
              turnControl.activeTurnID == turnID else { return }
        apply(thread)
        turnControl.activeTurnID = nil
        turnControl.turnTask?.cancel()
        finalizeActiveResponseForCancellation()
        finishGeneration(submissionID: turnControl.activeSubmissionID)
    }

    func applySuccessfulSteer(_ submission: ChatManualSubmission, context: ChatContext?, awaitsOutput: Bool) async {
        turnControl.lastManualSubmission = submission
        if submission.clearsComposerOnDelivery { composer.clearComposer(ifMatching: submission.composerSnapshot) }
        timeline.messages.append(ChatMessage(
            role: .user,
            text: submission.text,
            context: context,
            images: submission.images,
            isSteer: true,
            runID: turnControl.activeTurnHandleID,
            timestamp: .now
        ))
        if awaitsOutput { turnControl.isAwaitingTurnOutput = true }
    }

    func requeue(_ input: ChatManualSubmission) {
        guard !turnControl.isReleased else { return }
        turnControl.pendingManualInputs.insert(input, at: 0)
    }

}
