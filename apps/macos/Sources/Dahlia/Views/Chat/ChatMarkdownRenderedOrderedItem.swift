import Foundation

struct ChatMarkdownRenderedOrderedItem: Equatable, Sendable {
    let marker: String
    let text: AttributedString
}
