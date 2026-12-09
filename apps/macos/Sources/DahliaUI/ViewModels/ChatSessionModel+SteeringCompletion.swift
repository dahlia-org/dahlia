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

package extension ChatSessionModel {
    func completeSuccessfulSteer(
        _ input: ChatManualSubmission,
        context: ChatContext?,
        state: ChatSteerCompletionState
    ) async {
        guard !Task.isCancelled,
              isGenerating,
              activeSubmissionID == state.submissionID,
              activeTurnID == state.turnID,
              backendThreadID == state.threadID else { return }

        await applySuccessfulSteer(
            input,
            context: context,
            awaitsOutput: turnOutputGeneration == state.outputGeneration
        )
    }
}
