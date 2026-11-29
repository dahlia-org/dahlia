struct ChatMarkdownParseResult: Equatable {
    let blocks: [ChatMarkdownBlock]
    let stablePrefixBlockCount: Int
    let reparseSource: String
}
