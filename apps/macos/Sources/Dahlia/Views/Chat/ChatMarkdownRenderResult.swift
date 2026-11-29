struct ChatMarkdownRenderResult: Equatable, Sendable {
    let blocks: [ChatMarkdownRenderedBlock]
    let stablePrefixBlockCount: Int
    let reparseSource: String
}
