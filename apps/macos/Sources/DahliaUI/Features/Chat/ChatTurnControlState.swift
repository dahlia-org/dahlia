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

    package var operationErrorMessage: String?

    package var noticeMessage: String?

    package var mcpServersNeedingSignIn: [String] = []

    package var toolActivity: ChatToolActivity?

    package var activeTurnID: String?

    package var activeTurnHandleID: UUID?

    package var isPreparingTurn = false

    package var isAwaitingTurnOutput = false

    package var isFinalizingTurn = false

    package var lastSubmittedText: String?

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

    @ObservationIgnored var lastManualSubmission: ChatManualSubmission?

    package var activeSteeringManualSubmission: ChatManualSubmission?

    @ObservationIgnored var activeTurnSupportsImages: Bool?

    @ObservationIgnored var activeTurnIsCommand = false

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
