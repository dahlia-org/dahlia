import Foundation

package extension ChatSessionController {
    var showsProjectOrganizationShortcut: Bool {
        backendThreadID == nil && timeline.messages.isEmpty
    }

    var canSendProjectOrganizationShortcut: Bool {
        showsProjectOrganizationShortcut && isBoundToCurrentAccount && !turnControl.isGenerating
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
