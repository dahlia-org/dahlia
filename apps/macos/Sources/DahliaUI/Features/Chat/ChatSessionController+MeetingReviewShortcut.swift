package extension ChatSessionController {
    var showsMeetingReviewShortcut: Bool {
        backendThreadID == nil && timeline.messages.isEmpty
    }

    var canSendMeetingReviewShortcut: Bool {
        showsMeetingReviewShortcut
            && isBoundToCurrentAccount
            && !turnControl.isGenerating
            && !turnControl.isTurnCleanupPending
    }

    func sendMeetingReviewShortcut() {
        guard canSendMeetingReviewShortcut else { return }
        usageTelemetryReporter(.aiChatPromptSubmitted)
        submit(ChatMeetingReviewShortcut.prompt)
    }
}
