import Foundation

package extension ChatSessionModel {
    var showsProjectOrganizationShortcut: Bool {
        backendThreadID == nil && messages.isEmpty
    }

    var canSendProjectOrganizationShortcut: Bool {
        showsProjectOrganizationShortcut && isBoundToCurrentAccount && !isGenerating
    }

    func sendProjectOrganizationShortcut(
        now: Date = .now,
        calendar: Calendar = .current
    ) {
        guard canSendProjectOrganizationShortcut else { return }
        usageTelemetryReporter(.aiChatPromptSubmitted)
        submit(ChatProjectOrganizationShortcut.prompt(now: now, calendar: calendar))
    }
}
