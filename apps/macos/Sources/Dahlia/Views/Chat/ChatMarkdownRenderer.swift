import Foundation

actor ChatMarkdownRenderer: ChatMarkdownRendering {
    private let cache: ChatMarkdownCache
    private var previousParsedBlocks: [ChatMarkdownBlock] = []
    private var previousRenderedBlocks: [ChatMarkdownRenderedBlock] = []

    init(cache: ChatMarkdownCache = .shared) {
        self.cache = cache
    }

    func blocks(
        for markdown: String,
        cacheResult: Bool
    ) async throws -> ChatMarkdownRenderResult {
        try Task.checkCancellation()
        if cacheResult, let result = await cache.result(for: markdown) {
            return result
        }

        let parsed = try ChatMarkdownParser.parseTrackingUnstableTail(markdown)
        let blocks = try renderReusingStablePrefix(parsed.blocks)
        let result = ChatMarkdownRenderResult(
            blocks: blocks,
            stablePrefixBlockCount: parsed.stablePrefixBlockCount,
            reparseSource: parsed.reparseSource
        )
        if cacheResult {
            await cache.insert(result, for: markdown)
        }
        return result
    }

    @concurrent nonisolated func pendingBlocks(
        reparseSource: String,
        suffix: String
    ) async throws -> [ChatMarkdownRenderedBlock] {
        try Task.checkCancellation()
        let blocks = try ChatMarkdownParser.parse(reparseSource + suffix)
        return try ChatMarkdownBlockRenderer.render(blocks)
    }

    func cache(
        _ result: ChatMarkdownRenderResult,
        for markdown: String
    ) async {
        await cache.insert(result, for: markdown)
    }

    private func renderReusingStablePrefix(
        _ parsedBlocks: [ChatMarkdownBlock]
    ) throws -> [ChatMarkdownRenderedBlock] {
        let reusableCount = zip(previousParsedBlocks, parsedBlocks)
            .prefix(while: { $0.0 == $0.1 })
            .count
        var renderedBlocks = Array(previousRenderedBlocks.prefix(reusableCount))
        renderedBlocks.reserveCapacity(parsedBlocks.count)
        for block in parsedBlocks.dropFirst(reusableCount) {
            try Task.checkCancellation()
            try renderedBlocks.append(ChatMarkdownBlockRenderer.render(block))
        }
        previousParsedBlocks = parsedBlocks
        previousRenderedBlocks = renderedBlocks
        return renderedBlocks
    }

}
