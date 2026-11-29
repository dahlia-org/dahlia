protocol ChatMarkdownRendering: Sendable {
    func blocks(
        for markdown: String,
        cacheResult: Bool
    ) async throws -> ChatMarkdownRenderResult

    func pendingBlocks(
        reparseSource: String,
        suffix: String
    ) async throws -> [ChatMarkdownRenderedBlock]

    func cache(
        _ result: ChatMarkdownRenderResult,
        for markdown: String
    ) async
}
