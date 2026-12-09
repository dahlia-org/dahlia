import DahliaFoundation
import Foundation

/// Legacy LLM structured output. Kept only for fallback decoding.
package struct SummaryResult: Codable {
    package let title: String
    package let summary: String
    package let tags: [String]
    package let actionItems: [SummaryActionItem]

    package init(title: String, summary: String, tags: [String], actionItems: [SummaryActionItem] = []) {
        self.title = title
        self.summary = summary
        self.tags = tags
        self.actionItems = actionItems
    }

    private enum CodingKeys: String, CodingKey {
        case title
        case summary
        case tags
        case actionItems = "action_items"
    }
}
