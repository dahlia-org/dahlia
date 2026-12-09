import DahliaFoundation
import Foundation

package struct ChatSteerCompletionState {
    package let submissionID: UUID
    package let threadID: String
    package let turnID: String
    package let outputGeneration: UInt

    package init(submissionID: UUID, threadID: String, turnID: String, outputGeneration: UInt) {
        self.submissionID = submissionID
        self.threadID = threadID
        self.turnID = turnID
        self.outputGeneration = outputGeneration
    }
}

package extension ChatSessionController {
    func completeSuccessfulSteer(
        _ input: ChatManualSubmission,
        context: ChatContext?,
        state: ChatSteerCompletionState
    ) async {
        guard !Task.isCancelled,
              turnControl.isGenerating,
              turnControl.activeSubmissionID == state.submissionID,
              turnControl.activeTurnID == state.turnID,
              backendThreadID == state.threadID else { return }

        await applySuccessfulSteer(
            input,
            context: context,
            awaitsOutput: turnControl.turnOutputGeneration == state.outputGeneration
        )
    }
}
