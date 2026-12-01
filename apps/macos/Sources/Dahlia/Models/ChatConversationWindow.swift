import Foundation

/// Session-owned display state. Latest follows a rolling suffix; history freezes message identities, not offsets.
struct ChatConversationWindow {
    static let pageSize = 40
    private struct Page {
        let firstID: String
        let lastID: String
    }

    private struct Source: Equatable {
        let count: Int
        let firstID: String?
        let lastID: String?
    }

    private var source: Source?
    private var selected: Page?
    private var earlierPages: [Page] = []
    private var laterPages: [Page] = []
    private(set) var range = 0 ..< 0
    private(set) var revision = 0
    var isFollowingLatest: Bool { selected == nil }

    mutating func update(in messages: [ChatMessage]) {
        let next = Source(count: messages.count, firstID: messages.first?.id, lastID: messages.last?.id)
        let anchorsMatch: Bool = if let selected {
            range.upperBound <= messages.count && !range.isEmpty && messages[range.lowerBound].id == selected.firstID
                && messages[range.upperBound - 1].id == selected.lastID
        } else { true }
        guard next != source || !anchorsMatch else { return }
        source = next
        if selected != nil, anchorsMatch { return }
        if let selected, let resolved = resolve(selected, in: messages) {
            range = resolved
        } else {
            if selected != nil { revision += 1 }
            selected = nil
            earlierPages = []
            laterPages = []
            range = latestRange(in: messages)
        }
    }

    mutating func earlier(in messages: [ChatMessage]) {
        update(in: messages)
        guard range.lowerBound > 0, let current = page(for: range, in: messages) else { return }
        let previous = earlierPages.popLast().flatMap { resolve($0, in: messages) }
        var target = max(0, range.lowerBound - Self.pageSize) ..< range.lowerBound
        if let previous, previous.upperBound == range.lowerBound { target = previous }
        laterPages.append(current)
        select(target, in: messages)
    }

    mutating func later(in messages: [ChatMessage]) {
        update(in: messages)
        guard range.upperBound < messages.count, let current = page(for: range, in: messages) else { return }
        let next = laterPages.popLast().flatMap { resolve($0, in: messages) }
        var target = range.upperBound ..< min(messages.count, range.upperBound + Self.pageSize)
        if let next, next.lowerBound == range.upperBound { target = next }
        earlierPages.append(current)
        select(target, in: messages)
    }

    /// A tool-result row can disappear into its earlier call. Keep surviving rows on the reader's page;
    /// use the call as its replacement only when the entire selected page was folded away.
    mutating func reconcileHistory(_ merge: ChatMessage.HistoryMerge, replacing previous: [ChatMessage]) {
        guard !merge.replacements.isEmpty else { return }
        let available = Set(merge.messages.map(\.id))
        func remap(_ page: Page) -> Page? {
            guard let oldRange = resolve(page, in: previous) else { return nil }
            let survivors = previous[oldRange].filter { available.contains($0.id) }
            if let first = survivors.first, let last = survivors.last {
                return Page(firstID: first.id, lastID: last.id)
            }
            guard let replacement = merge.replacements[page.firstID] else { return nil }
            return Page(firstID: replacement, lastID: replacement)
        }
        if let page = selected { selected = remap(page) }
        earlierPages = earlierPages.compactMap(remap)
        laterPages = laterPages.compactMap(remap)
    }

    mutating func latest(in messages: [ChatMessage]) {
        selected = nil
        earlierPages = []
        laterPages = []
        range = latestRange(in: messages)
        revision += 1
    }

    /// Freeze the requesting page before its owner publishes an insertion, without changing reader intent.
    mutating func freeze(in messages: [ChatMessage]) {
        selected = page(for: range, in: messages)
    }

    private mutating func select(_ target: Range<Int>, in messages: [ChatMessage]) {
        selected = page(for: target, in: messages)
        range = target
        revision += 1
    }

    private func latestRange(in messages: [ChatMessage]) -> Range<Int> {
        max(0, messages.count - Self.pageSize) ..< messages.count
    }

    private func page(for range: Range<Int>, in messages: [ChatMessage]) -> Page? {
        guard !range.isEmpty else { return nil }
        return Page(firstID: messages[range.lowerBound].id, lastID: messages[range.upperBound - 1].id)
    }

    private func resolve(_ page: Page, in messages: [ChatMessage]) -> Range<Int>? {
        guard let start = messages.firstIndex(where: { $0.id == page.firstID }),
              let last = messages.lastIndex(where: { $0.id == page.lastID }), last >= start, last - start < Self.pageSize else { return nil }
        return start ..< (last + 1)
    }
}
