import Foundation

public extension L10n {

    // MARK: - Chat

    static var chatSteer: String { String(localized: "Steer", bundle: bundle) }
    static var chatQueue: String { String(localized: "Queue", bundle: bundle) }
    static var chatSendNow: String { String(localized: "Send now", bundle: bundle) }
    static var chatClearCommandDescription: String {
        String(localized: "Start a fresh session; earlier messages stay visible", bundle: bundle)
    }

    static var chatFreshSessionArmed: String { String(localized: "Your next message starts a fresh session", bundle: bundle) }
    static var chatFreshSessionArmedDetail: String {
        String(localized: "The agent won't see earlier messages in this thread.", bundle: bundle)
    }

    static var chatKeepCurrentSession: String { String(localized: "Keep the current session", bundle: bundle) }
    static var chatNewSession: String { String(localized: "New session", bundle: bundle) }
    static var chatFollowUpBehavior: String { String(localized: "Follow-up behavior", bundle: bundle) }
    static var chatSettledSection: String { String(localized: "chat.settledSection", bundle: bundle) }

    static func chatShowMore(_ count: Int) -> String {
        String(format: String(localized: "chat.showMore", bundle: bundle), locale: .current, count)
    }

    static var chatSettleThread: String { String(localized: "chat.settleThread", bundle: bundle) }
    static var chatCannotSettleActiveThread: String { String(localized: "chat.cannotSettleActiveThread", bundle: bundle) }
    static var chatUnsettleThread: String { String(localized: "chat.unsettleThread", bundle: bundle) }

    static func chatSettleThreads(_ count: Int) -> String {
        String(format: String(localized: "chat.settleThreads", bundle: bundle), locale: .current, count)
    }

    static func chatUnsettleThreads(_ count: Int) -> String {
        String(format: String(localized: "chat.unsettleThreads", bundle: bundle), locale: .current, count)
    }

    static var chatContinueAfterRestart: String { String(localized: "Continue chats after a crash", bundle: bundle) }
    static var chatContinueAfterRestartHelp: String { String(localized: "chat.continueAfterRestart.help", bundle: bundle) }
    static var chatContinuedAfterRestart: String { String(localized: "chat.continuedAfterRestart", bundle: bundle) }
    static var chatFollowUpHelp: String { String(
        localized: "While responding, send using the default behavior. Hold Command or press Command-Return to use the other action.",
        bundle: bundle
    ) }
    static var chatQueuePaused: String { String(localized: "Queue paused", bundle: bundle) }
    static var chatSkipAndContinue: String { String(localized: "Skip and continue", bundle: bundle) }
    static var chatResumeQueue: String { String(localized: "Resume queue", bundle: bundle) }

    static var chatNoticeExpanded: String { String(localized: "Chat notice expanded", bundle: bundle) }
    static var chatNoticeCollapsed: String { String(localized: "Chat notice collapsed", bundle: bundle) }
    static var omnigent: String { String(localized: "Omnigent", bundle: bundle) }
    static var omnigentConnectionChanged: String { String(localized: "settings.agents.omnigent.connectionChanged", bundle: bundle) }
    static var omnigentEnabledHelp: String { String(localized: "settings.agents.omnigent.enabledHelp", bundle: bundle) }
    static var omnigentRefresh: String { String(localized: "sidebar.omnigent.refresh", bundle: bundle) }
    static var omnigentNoSessions: String { String(localized: "sidebar.omnigent.noSessions", bundle: bundle) }
    static var omnigentNoMessages: String { String(localized: "omnigent.session.noMessages", bundle: bundle) }
    static var omnigentOpenInBrowser: String { String(localized: "omnigent.session.openInBrowser", bundle: bundle) }
    static var chatSlashCommands: String { String(localized: "Commands and skills", bundle: bundle) }
    static var chatNoMatchingCommands: String { String(localized: "No matching commands or skills.", bundle: bundle) }
    static var chatCommandsLoadFailed: String { String(localized: "Could not load commands. Type / again to retry.", bundle: bundle) }

    static var chat: String { String(localized: "Chat", bundle: bundle) }
    static var dahliaAI: String { String(localized: "Dahlia AI", bundle: bundle) }
    static var newChat: String { String(localized: "New chat", bundle: bundle) }
    static func chatIntakeSource(_ source: String) -> String {
        String(format: String(localized: "chat.intakeSource", bundle: bundle), locale: .current, source)
    }

    static func chatIntakeReadOnly(_ source: String) -> String {
        String(format: String(localized: "chat.intakeReadOnly", bundle: bundle), locale: .current, source)
    }

    static var chatIntakeEmptyTitle: String { String(localized: "chat.intakeEmptyTitle", bundle: bundle) }
    static func chatIntakeEmptyDescription(_ source: String) -> String {
        String(format: String(localized: "chat.intakeEmptyDescription", bundle: bundle), locale: .current, source)
    }

    static var chatReadOnly: String { String(localized: "chat.readOnly", bundle: bundle) }
    static var chatReadOnlyEmptyTitle: String { String(localized: "chat.readOnlyEmptyTitle", bundle: bundle) }
    static var chatReadOnlyEmptyDescription: String { String(localized: "chat.readOnlyEmptyDescription", bundle: bundle) }

    static var chatHistory: String { String(localized: "Chat history", bundle: bundle) }
    static var chatWelcomeTitle: String { String(localized: "How can I help?", bundle: bundle) }
    static var chatConnectorSettings: String { String(localized: "Connector settings", bundle: bundle) }
    static var chatNoMCPServers: String { String(localized: "No connectors registered.", bundle: bundle) }
    static var chatAppIntegrations: String { String(localized: "App integrations", bundle: bundle) }
    static var chatConfigureAppIntegrations: String { String(localized: "Configure app integrations", bundle: bundle) }
    static var recentChats: String { String(localized: "Recent chats", bundle: bundle) }
    static var noRecentChats: String { String(localized: "No recent chats", bundle: bundle) }
    static var loadMore: String { String(localized: "Load more", bundle: bundle) }
    static var chatEarlierMessages: String { String(localized: "Earlier messages", bundle: bundle) }
    static var chatLatestMessages: String { String(localized: "Latest messages", bundle: bundle) }
    static var chatLaterMessages: String { String(localized: "Later messages", bundle: bundle) }
    static var showChatFullScreen: String { String(localized: "Show chat full screen", bundle: bundle) }
    static var hideChat: String { String(localized: "Hide chat", bundle: bundle) }
    static var showChat: String { String(localized: "Show chat", bundle: bundle) }
    static var shown: String { String(localized: "Shown", bundle: bundle) }
    static var hidden: String { String(localized: "Hidden", bundle: bundle) }
    static var sendMessage: String { String(localized: "Send message", bundle: bundle) }
    static var stopGenerating: String { String(localized: "Stop generating", bundle: bundle) }
    static var chatThinking: String { String(localized: "Thinking", bundle: bundle) }
    static var chatCompactDoesNotSupportImages: String { String(localized: "Remove attached images before compacting context", bundle: bundle)
    }

    static var chatCompacting: String { String(localized: "Compacting context", bundle: bundle) }
    static var chatNothingToCompact: String { String(localized: "There is no new conversation to compact", bundle: bundle) }
    static var chatCompactCommandDescription: String {
        String(localized: "Summarize the conversation and reduce context usage", bundle: bundle)
    }

    static func chatCompacted(from before: String, to after: String) -> String {
        String(localized: "Context compacted \(before) → \(after) tokens", bundle: bundle)
    }

    static var messageDahliaAI: String { String(localized: "Message Dahlia AI", bundle: bundle) }
    static var addToChat: String { String(localized: "Add to chat", bundle: bundle) }
    static var selectModel: String { String(localized: "Select model", bundle: bundle) }
    static var chatImage: String { String(localized: "Image", bundle: bundle) }
    static var attachChatImages: String { String(localized: "Attach images", bundle: bundle) }
    static var chatAttachedImage: String { String(localized: "Attached image", bundle: bundle) }
    static var chatAttachedImages: String { String(localized: "Attached images", bundle: bundle) }
    static var chatImageUnavailable: String { String(localized: "Image unavailable", bundle: bundle) }
    static var removeChatAttachedImage: String { String(localized: "Remove attached image", bundle: bundle) }
    static var chatPreparingImages: String { String(localized: "Preparing images…", bundle: bundle) }
    static var chatModelDoesNotSupportImages: String {
        String(localized: "The selected model does not support images. Choose another model or remove the images.", bundle: bundle)
    }

    static func chatImageLimitReached(_ count: Int) -> String {
        String(localized: "You can attach up to \(count) images.", bundle: bundle)
    }

    static func chatImagesUnavailable(_ count: Int) -> String {
        String(localized: "Could not attach \(count) image(s).", bundle: bundle)
    }

    static var chatApprovalCommandTitle: String {
        String(localized: "The assistant wants to run a command.", bundle: bundle)
    }

    static var chatApprovalFileChangeTitle: String {
        String(localized: "The assistant wants to change files.", bundle: bundle)
    }

    static var chatApprovalMCPToolTitle: String {
        String(localized: "The assistant wants to change Dahlia data.", bundle: bundle)
    }

    static var chatApprovalConfirmationTitle: String {
        String(localized: "chat.approval.confirmation.title", bundle: bundle)
    }

    static var chatApprovalContinue: String { String(localized: "chat.approval.continue", bundle: bundle) }
    static var chatApprovalAllowOnce: String { String(localized: "Allow once", bundle: bundle) }
    static var chatApprovalAllowSameFiles: String {
        String(localized: "Allow changes to the same files in this chat", bundle: bundle)
    }

    static var chatApprovalAllowSimilarCommands: String { String(localized: "Allow similar commands", bundle: bundle) }
    static var chatApprovalSimilarCommandScope: String {
        String(localized: "Commands that will be allowed without asking again", bundle: bundle)
    }

    static func chatApprovalAddFile(_ path: String) -> String {
        String(localized: "Add file: \(path)", bundle: bundle)
    }

    static func chatApprovalDeleteFile(_ path: String) -> String {
        String(localized: "Delete file: \(path)", bundle: bundle)
    }

    static func chatApprovalUpdateFile(_ path: String) -> String {
        String(localized: "Update file: \(path)", bundle: bundle)
    }

    static func chatApprovalMoveFile(_ path: String, to destination: String) -> String {
        String(localized: "Move file: \(path) → \(destination)", bundle: bundle)
    }

    static var chatApprovalDeny: String { String(localized: "Deny", bundle: bundle) }
    static var chatUserInputOther: String { String(localized: "Other", bundle: bundle) }
    static var chatUserInputSubmit: String { String(localized: "Submit", bundle: bundle) }
    static var chatCustomInstructions: String { String(localized: "settings.agents.customInstructions", bundle: bundle) }
    static var chatCustomInstructionsUseForSummary: String { String(
        localized: "settings.agents.customInstructions.useForSummary",
        bundle: bundle
    ) }
    static var chatCustomInstructionsHelp: String { String(localized: "settings.agents.customInstructions.help", bundle: bundle) }
    static var chatCustomInstructionsDetails: String { String(localized: "settings.agents.customInstructions.details", bundle: bundle) }
    static var chatCustomInstructionsInfo: String { String(localized: "settings.agents.customInstructions.info", bundle: bundle) }
    static var autoReviewSettings: String { String(localized: "Auto review", bundle: bundle) }
    static var autoReviewModel: String { String(localized: "Reviewer model", bundle: bundle) }
    static var autoReviewModelHelp: String { String(localized: "settings.agents.autoReview.model.help", bundle: bundle) }
    static var autoReviewUseChatModel: String { String(localized: "Same as chat", bundle: bundle) }
    static var autoReviewTriage: String { String(localized: "settings.agents.autoReview.triage", bundle: bundle) }
    static var autoReviewTriageHelp: String { String(localized: "settings.agents.autoReview.triage.help", bundle: bundle) }
    static var autoReviewTriageUnavailable: String { String(localized: "settings.agents.autoReview.triage.unavailable", bundle: bundle) }
    static var autoReviewSettingsDescription: String { String(
        localized: "Used when AI reviews tool actions. Reviews send chat history and the planned action to this model and incur additional usage. Changes apply to the next review.",
        bundle: bundle
    ) }

    static var chatApprovalMethod: String { String(localized: "Approval method", bundle: bundle) }
    static var chatChangePermissions: String { String(localized: "Change permissions", bundle: bundle) }
    static var chatApprovalAsk: String { String(localized: "Always ask", bundle: bundle) }
    static var chatApprovalAskDescription: String { String(
        localized: "Confirm before making changes or sending content.",
        bundle: bundle
    ) }
    static var chatApprovalAutoReview: String { String(localized: "Ask with AI", bundle: bundle) }
    static var chatApprovalAutoReviewDescription: String { String(
        localized: "AI stops potentially unsafe actions.",
        bundle: bundle
    ) }

    static var chatApprovalFullAccess: String { String(localized: "Skip all approvals", bundle: bundle) }
    static var chatApprovalFullAccessDescription: String { String(
        localized: "Run without asking. Use with caution.",
        bundle: bundle
    ) }

    static var chatApprovalSandboxScope: String { String(
        localized: "File operations run in a sandbox and cannot access files outside the allowed scope.", bundle: bundle
    ) }

    static func chatApprovalUpdateFailed(_ detail: String) -> String { String(
        localized: "Could not update the approval method: \(detail)",
        bundle: bundle
    ) }
    static var chatApprovalDetailsTooLarge: String {
        String(localized: "This request is too large to review completely, so it cannot be approved.", bundle: bundle)
    }

    static var chatApprovalUnsupportedScope: String {
        String(localized: "This request asks for permissions outside the allowed workspace and cannot be approved.", bundle: bundle)
    }

    static var openAISettings: String { String(localized: "Open Accounts and Workspaces Settings", bundle: bundle) }
    static var openAgentSettings: String { String(localized: "chat.openAgentSettings", bundle: bundle) }
    static var agentSettingsChanged: String { String(localized: "Agent settings changed. Please try again.", bundle: bundle) }
    static var settingsChangeApprovalTitle: String { String(localized: "chat.settingsChange.title", bundle: bundle) }
    static var chatModelLoading: String { String(localized: "Loading models…", bundle: bundle) }
    static var chatThreadRunning: String { String(localized: "Chat is running", bundle: bundle) }
    static var chatThreadRunningShort: String { String(localized: "chat.thread.runningShort", bundle: bundle) }
    static var chatThreadWaitingShort: String { String(localized: "chat.thread.waitingShort", bundle: bundle) }
    static var chatThreadWaitingForUser: String {
        String(localized: "Waiting for your response or approval", bundle: bundle)
    }

    static var chatWindowUnavailable: String { String(localized: "This chat is no longer available.", bundle: bundle) }
    static var resize: String { String(localized: "Resize", bundle: bundle) }
    static func chatProjectOrganizationShortcutTitle(_ days: Int) -> String {
        String(localized: "Organize meetings and Projects from the last \(days) days", bundle: bundle)
    }

    static var chatMeetingReviewShortcutTitle: String {
        String(localized: "Review meeting speech", bundle: bundle)
    }

    static func chatProjectOrganizationShortcutPrompt(
        days: Int,
        createdFrom: String,
        createdBefore: String
    ) -> String {
        String(
            format: String(localized: "Project organization chat shortcut prompt", bundle: bundle),
            locale: .current,
            Int64(days),
            createdFrom,
            createdBefore
        )
    }

    static var copyChatMessage: String { String(localized: "Copy message", bundle: bundle) }
    static var chatForkFromResponse: String { String(localized: "Fork from this response (coming soon)", bundle: bundle) }
    static var copyCodeBlock: String { String(localized: "Copy code", bundle: bundle) }
    static var chatReasoning: String { String(localized: "Thought process", bundle: bundle) }
    static var selected: String { String(localized: "Selected", bundle: bundle) }
    static var responsePerformance: String { String(localized: "Response performance", bundle: bundle) }
    static var meetingReferences: String { String(localized: "Meeting references", bundle: bundle) }
    static var addMeetingReference: String { String(localized: "Add meeting reference", bundle: bundle) }
    static func removeMeetingReference(_ name: String) -> String { String(
        localized: "Remove meeting reference \(name)",
        bundle: bundle
    ) }
    static var noMatchingMeetingReferences: String { String(
        localized: "No matching meetings",
        bundle: bundle
    ) }
    static var meetingUnavailable: String { String(localized: "Meeting unavailable", bundle: bundle) }
    static var showMeetingReferenceDetails: String { String(localized: "Show meeting details", bundle: bundle) }
}
