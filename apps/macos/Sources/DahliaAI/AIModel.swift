import DahliaFoundation
import Foundation

package struct AIModel: Codable, Hashable, Identifiable, Sendable {
    package let id: String
    package let model: String
    package let displayName: String
    package let description: String
    package let hidden: Bool
    package let isDefault: Bool
    package let supportedReasoningEfforts: [ReasoningEffortOption]
    package let defaultReasoningEffort: String
    package let inputModalities: [String]?

    package init(
        id: String,
        model: String,
        displayName: String,
        description: String,
        hidden: Bool,
        isDefault: Bool,
        supportedReasoningEfforts: [ReasoningEffortOption],
        defaultReasoningEffort: String,
        inputModalities: [String]?
    ) {
        self.id = id
        self.model = model
        self.displayName = displayName
        self.description = description
        self.hidden = hidden
        self.isDefault = isDefault
        self.supportedReasoningEfforts = supportedReasoningEfforts
        self.defaultReasoningEffort = defaultReasoningEffort
        self.inputModalities = inputModalities
    }

    package var supportsImages: Bool {
        inputModalities?.contains("image") ?? true
    }
}
