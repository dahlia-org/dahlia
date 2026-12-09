import DahliaFoundation

package struct WorkspaceAISettingsLegacyValues: Equatable, Sendable {
    package let chatModelID: String
    package let chatReasoningEffort: String

    package func apply(to workspace: inout WorkspaceRecord) {
        workspace.chatModelID = chatModelID
        workspace.chatReasoningEffort = chatReasoningEffort
    }

    package init(chatModelID: String, chatReasoningEffort: String) {
        self.chatModelID = chatModelID
        self.chatReasoningEffort = chatReasoningEffort
    }
}
