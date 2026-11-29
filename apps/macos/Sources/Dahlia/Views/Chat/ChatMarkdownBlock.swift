enum ChatMarkdownBlock: Equatable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case unorderedList([String])
    case orderedList([ChatMarkdownOrderedItem])
    case blockquote(String)
    case table(ChatMarkdownTable)
    case code(language: String?, text: String)
    case divider
}

struct ChatMarkdownTable: Equatable {
    let header: [String]
    let rows: [[String]]
    let alignments: [ChatMarkdownTableAlignment]
}

enum ChatMarkdownTableAlignment: Equatable, Sendable {
    case left
    case center
    case right
}
