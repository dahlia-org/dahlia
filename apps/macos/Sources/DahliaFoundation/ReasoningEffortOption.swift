import Foundation

package struct ReasoningEffortOption: Codable, Hashable, Identifiable {
    package nonisolated static let defaultValue = "medium"

    package let reasoningEffort: String
    package let description: String

    package var id: String { reasoningEffort }

    package var displayName: String {
        switch reasoningEffort {
        case "none": L10n.reasoningEffortNone
        case "minimal": L10n.reasoningEffortMinimal
        case "low": L10n.reasoningEffortLow
        case Self.defaultValue: L10n.reasoningEffortMedium
        case "high": L10n.reasoningEffortHigh
        case "xhigh": L10n.reasoningEffortExtraHigh
        case "max": L10n.reasoningEffortMax
        case "ultra": L10n.reasoningEffortUltra
        default: reasoningEffort
        }
    }

    package init(
        reasoningEffort: String,
        description: String
    ) {
        self.reasoningEffort = reasoningEffort
        self.description = description
    }
}
