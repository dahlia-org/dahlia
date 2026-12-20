import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatTurnControlState {
    package var isRestoring = false

    @ObservationIgnored var runtimeState: ChatRuntimeState?

    @ObservationIgnored var displayedRunID: UUID?

    @ObservationIgnored var synchronizedRunID: UUID?

    @ObservationIgnored var isFollowingRun = false

    @ObservationIgnored var lostRunEvents = false

    package var needsRestore = false

    package var isGenerating = false

    package var isReauthenticating = false

    package var operationErrorMessage: String?

    package var noticeMessage: String?

    package var mcpServersNeedingSignIn: [String] = []

    package var toolActivity: ChatToolActivity?

    package var activeTurnID: String?

    package var activeTurnHandleID: UUID?

    package var isPreparingTurn = false

    package var isAwaitingTurnOutput = false

    package var isFinalizingTurn = false

    package var lastSubmittedText: String? { lastManualSubmission?.text }

    package var isCompacting = false

    @ObservationIgnored var isStopRequested = false

    package var isTurnCleanupPending = false

    @ObservationIgnored var isRequestingTurnHandle = false

    @ObservationIgnored var isReleased = false

    @ObservationIgnored var didUnsubscribe = false

    @ObservationIgnored var threadLeaseID: UUID?

    package var isQueuePaused = false

    package var pendingManualInputs: [ChatManualSubmission] = []

    @ObservationIgnored var preparingSubmission: (input: ChatManualSubmission, fromQueue: Bool)?

    @ObservationIgnored var preparingManualComposerSnapshot: ChatComposerSnapshot?

    var lastManualSubmission: ChatManualSubmission?

    package var activeSteeringManualSubmission: ChatManualSubmission?

    @ObservationIgnored var activeTurnSupportsImages: Bool?

    @ObservationIgnored var activeTurnDefersSteering = false

    @ObservationIgnored var activeSubmissionID: UUID?

    @ObservationIgnored var activeResponseID: String?

    @ObservationIgnored var activeOutputItemIDs: Set<String> = []

    @ObservationIgnored var turnOutputGeneration: UInt = 0

    @ObservationIgnored var turnTask: Task<Void, Never>?

    @ObservationIgnored var steerTask: Task<Void, Never>?

    package var failedSubmission: SubmissionFailure?

    @ObservationIgnored var restoreTask: Task<Void, Never>?

    package var showsStandaloneThinking: Bool {
        // A running compaction shows its own progress row.
        isGenerating && !isCompacting && (isPreparingTurn || isAwaitingTurnOutput || isFinalizingTurn)
    }

    package struct SubmissionFailure {
        package let input: ChatManualSubmission
        package let message: String?

        package init(input: ChatManualSubmission, message: String? = nil) {
            self.input = input
            self.message = message
        }
    }

    package init() {}

    func recoverProviderSignIn(after error: any Error, using service: any ChatServicing) async -> String {
        guard !Task.isCancelled, !isStopRequested,
              case let PiRuntimeError.providerSignInRequired(provider) = error else { return error.localizedDescription }
        let submissionID = activeSubmissionID
        isReauthenticating = true
        noticeMessage = L10n.piReconnecting
        defer {
            if activeSubmissionID == submissionID {
                isReauthenticating = false
                if noticeMessage == L10n.piReconnecting { noticeMessage = nil }
            }
        }
        do {
            let restored = try await service.reauthenticateProvider(provider) { url in
                await MainActor.run { !Task.isCancelled && NSWorkspace.shared.open(url) }
            }
            return restored ? L10n.piSignInRestored : error.localizedDescription
        } catch {
            return error.localizedDescription
        }
    }

    func beginFollowing(_ handle: ChatTurnHandle) -> (UUID, String) {
        lastManualSubmission = nil
        activeTurnDefersSteering = handle.defersSteering
        if var input = preparingSubmission?.input {
            // The automatic turn won admission. Retry the original input only after it finishes.
            input.deliveryMode = .queue
            input.clearsComposerOnDelivery = false
            pendingManualInputs.insert(input, at: 0)
            preparingSubmission = nil
            preparingManualComposerSnapshot = nil
            isPreparingTurn = false
            activeTurnDefersSteering = true
        }
        let submissionID = UUID.v7()
        let responseID = UUID.v7().uuidString
        activeSubmissionID = submissionID
        activeResponseID = responseID
        activeTurnHandleID = handle.id
        lostRunEvents = false
        isFollowingRun = true
        isGenerating = true
        isAwaitingTurnOutput = true
        isStopRequested = false
        return (submissionID, responseID)
    }

    package func publishStreamingOutput(
        itemID: String,
        using updateLimiter: ChatStreamingUpdateLimiter
    ) {
        activeOutputItemIDs.insert(itemID)
        turnOutputGeneration &+= 1
        let wasAwaitingOutput = isAwaitingTurnOutput
        updateLimiter.submit(force: wasAwaitingOutput)
        if wasAwaitingOutput {
            isAwaitingTurnOutput = false
        }
    }

    package func completeStreamingOutput(
        itemID: String,
        using updateLimiter: ChatStreamingUpdateLimiter
    ) {
        activeOutputItemIDs.remove(itemID)
        updateLimiter.submit(force: true)
        isAwaitingTurnOutput = activeOutputItemIDs.isEmpty
    }
}
