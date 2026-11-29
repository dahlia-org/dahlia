struct ChatMarkdownProjection: Equatable, Sendable {
    let markdown: String
    let blocks: [ChatMarkdownRenderedBlock]
    let stablePrefixBlockCount: Int
    let reparseSource: String

    var renderResult: ChatMarkdownRenderResult {
        ChatMarkdownRenderResult(
            blocks: blocks,
            stablePrefixBlockCount: stablePrefixBlockCount,
            reparseSource: reparseSource
        )
    }
}
