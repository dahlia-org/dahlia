package extension ChatSessionModel {
    var showsMeetingReviewShortcut: Bool {
        backendThreadID == nil && messages.isEmpty
    }

    var canSendMeetingReviewShortcut: Bool {
        showsMeetingReviewShortcut
            && isBoundToCurrentAccount
            && !isGenerating
            && !isTurnCleanupPending
    }

    func sendMeetingReviewShortcut() {
        guard canSendMeetingReviewShortcut else { return }
        usageTelemetryReporter(.aiChatPromptSubmitted)
        submit(ChatMeetingReviewShortcut.prompt)
    }
}
