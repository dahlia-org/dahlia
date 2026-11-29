import Foundation

enum ChatMarkdownRenderedBlock: Equatable, Sendable {
    case paragraph(AttributedString)
    case heading(level: Int, text: AttributedString)
    case unorderedList([AttributedString])
    case orderedList([ChatMarkdownRenderedOrderedItem])
    case blockquote(AttributedString)
    case table(ChatMarkdownRenderedTable)
    case code(language: String?, text: String)
    case divider

}

struct ChatMarkdownRenderedTable: Equatable, Sendable {
    let header: [AttributedString]
    let rows: [[AttributedString]]
    let alignments: [ChatMarkdownTableAlignment]
}
