import Foundation

struct ChatSteerCompletionState {
    let submissionID: UUID
    let threadID: String
    let turnID: String
    let outputGeneration: UInt
}

extension ChatSessionModel {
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
