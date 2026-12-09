import DahliaAI
import Foundation

/// Session-owned display state. Latest follows a rolling suffix; history freezes message identities, not offsets.
package struct ChatConversationWindow {
    package static let pageSize = 40
    private struct Page {
        package let firstID: String
        package let lastID: String

        package init(firstID: String, lastID: String) {
            self.firstID = firstID
            self.lastID = lastID
        }
    }

    private struct Source: Equatable {
        package let count: Int
        package let firstID: String?
        package let lastID: String?

        package init(count: Int, firstID: String? = nil, lastID: String? = nil) {
            self.count = count
            self.firstID = firstID
            self.lastID = lastID
        }
    }

    private var source: Source?
    private var selected: Page?
    private var earlierPages: [Page] = []
    private var laterPages: [Page] = []
    package private(set) var range = 0 ..< 0
    package private(set) var revision = 0
    package var isFollowingLatest: Bool { selected == nil }

    package mutating func update(in messages: [ChatMessage]) {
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

    package mutating func earlier(in messages: [ChatMessage]) {
        update(in: messages)
        guard range.lowerBound > 0, let current = page(for: range, in: messages) else { return }
        let previous = earlierPages.popLast().flatMap { resolve($0, in: messages) }
        var target = max(0, range.lowerBound - Self.pageSize) ..< range.lowerBound
        if let previous, previous.upperBound == range.lowerBound { target = previous }
        laterPages.append(current)
        select(target, in: messages)
    }

    package mutating func later(in messages: [ChatMessage]) {
        update(in: messages)
        guard range.upperBound < messages.count, let current = page(for: range, in: messages) else { return }
        let next = laterPages.popLast().flatMap { resolve($0, in: messages) }
        var target = range.upperBound ..< min(messages.count, range.upperBound + Self.pageSize)
        if let next, next.lowerBound == range.upperBound { target = next }
        earlierPages.append(current)
        select(target, in: messages)
    }

    /// Apply normalization and requested reveal together, using the fetched boundary from its source.
    package mutating func applyHistory(_ merge: ChatMessage.HistoryMerge, replacing previous: [ChatMessage], reveal: Bool) {
        let previousRange = range
        if reveal { selected = page(for: range, in: previous) }
        reconcileHistory(merge, replacing: previous)
        update(in: merge.messages)
        guard reveal, merge.earlierCount > 0 else { return }
        let boundary = merge.earlierCount
        // Fully folded pages may now point inside the fetched prefix. They are already visible there.
        let fetchedIDs = Set(merge.messages.prefix(boundary).map(\.id))
        laterPages.removeAll { fetchedIDs.contains($0.firstID) }
        let survivors = previous[previousRange].filter { merge.replacements[$0.id] == nil }
        if let first = survivors.first, let last = survivors.last {
            laterPages.append(Page(firstID: first.id, lastID: last.id))
        }
        earlierPages = []
        select(max(0, boundary - Self.pageSize) ..< boundary, in: merge.messages)
    }

    /// A tool-result row can disappear into its earlier call. Keep surviving rows on the reader's page;
    /// use the call as its replacement only when the entire selected page was folded away.
    private mutating func reconcileHistory(_ merge: ChatMessage.HistoryMerge, replacing previous: [ChatMessage]) {
        guard !merge.replacements.isEmpty else { return }
        var positions: [String: Int] = [:]
        for index in previous.indices {
            positions[previous[index].id] = index
        }
        func remap(_ page: Page) -> Page? {
            guard let start = positions[page.firstID], let last = positions[page.lastID],
                  last >= start, last - start < Self.pageSize else { return nil }
            let survivors = previous[start ... last].filter { merge.replacements[$0.id] == nil }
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

    package mutating func latest(in messages: [ChatMessage]) {
        selected = nil
        earlierPages = []
        laterPages = []
        range = latestRange(in: messages)
        revision += 1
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

    package init() {}
}
