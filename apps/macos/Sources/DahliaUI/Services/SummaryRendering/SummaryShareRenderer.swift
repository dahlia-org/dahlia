import DahliaFoundation
import Foundation

package struct SummaryShareContent {
    package let html: String
    package let markdown: String

    package init(html: String, markdown: String) {
        self.html = html
        self.markdown = markdown
    }
}

package enum SummaryShareRenderer {
    package enum Destination {
        case googleDocs
        case slack
    }

    enum HTMLListKind {
        case bulleted
        case numbered

        package var element: String {
            switch self {
            case .bulleted:
                "ul"
            case .numbered:
                "ol"
            }
        }
    }

    package static func render(
        document: SummaryDocument,
        actionItemsHeading: String,
        for destination: Destination,
        screenshots: [MeetingScreenshotRecord] = []
    ) -> SummaryShareContent {
        let screenshotsByID = Dictionary(uniqueKeysWithValues: screenshots.map { ($0.id, $0) })
        return SummaryShareContent(
            html: renderHTML(
                document: document,
                actionItemsHeading: actionItemsHeading,
                destination: destination,
                screenshotsByID: screenshotsByID
            ),
            markdown: renderMarkdown(document: document, actionItemsHeading: actionItemsHeading)
        )
    }

    private static func renderMarkdown(document: SummaryDocument, actionItemsHeading: String) -> String {
        var chunks: [String] = []

        if let title = normalizedInlineMarkdown(document.title).nilIfBlank {
            chunks.append("# \(title)")
        }

        chunks.append(contentsOf: document.sections.compactMap(renderMarkdownSection))

        if let actionItems = renderMarkdownActionItems(document.actionItems, heading: actionItemsHeading) {
            chunks.append(actionItems)
        }

        return joinedChunks(chunks)
    }

    private static func renderMarkdownSection(_ section: SummarySection) -> String? {
        var chunks: [String] = []

        if let heading = normalizedInlineMarkdown(section.heading).nilIfBlank {
            chunks.append("## \(heading)")
        }

        chunks.append(contentsOf: section.blocks.compactMap(renderMarkdownBlock))
        return joinedChunks(chunks).nilIfBlank
    }

    private static func renderMarkdownBlock(_ block: SummaryBlock) -> String? {
        switch block.content {
        case let .paragraph(text):
            normalizedInlineMarkdown(text.text).nilIfBlank
        case let .bulletedList(items):
            renderMarkdownBulletList(items.map(\.text))
        case let .numberedList(items):
            items.enumerated()
                .compactMap { index, item in
                    normalizedInlineMarkdown(item.text).nilIfBlank.map { "\(index + 1). \($0)" }
                }
                .joined(separator: "\n")
                .nilIfBlank
        case let .checklist(items):
            items.compactMap { item in
                normalizedInlineMarkdown(item.text.text).nilIfBlank.map { "- [\(item.checked ? "x" : " ")] \($0)" }
            }
            .joined(separator: "\n")
            .nilIfBlank
        case let .quote(text):
            normalizedInlineMarkdown(text.text)
                .components(separatedBy: .newlines)
                .compactMap(\.nilIfBlank)
                .map { "> \($0)" }
                .joined(separator: "\n")
                .nilIfBlank
        case let .code(language, content):
            content.text.nilIfBlank.map { "```\(language)\n\($0)\n```" }
        case let .image(_, caption):
            normalizedInlineMarkdown(caption.text).nilIfBlank
        case let .heading(level, content):
            normalizedInlineMarkdown(content.text).nilIfBlank.map {
                "\(String(repeating: "#", count: clampedHeadingLevel(level))) \($0)"
            }
        case let .table(headers, rows):
            renderMarkdownTable(headers: headers, rows: rows)
        }
    }

    private static func renderMarkdownBulletList(_ items: [String]) -> String? {
        items.compactMap { item in
            normalizedInlineMarkdown(item).nilIfBlank.map { "- \($0)" }
        }
        .joined(separator: "\n")
        .nilIfBlank
    }

    private static func renderMarkdownTable(headers: [SummaryText], rows: [[SummaryText]]) -> String? {
        guard !headers.isEmpty else { return nil }

        let header = markdownTableRow(headers)
        let separator = "| " + headers.map { _ in "---" }.joined(separator: " | ") + " |"
        let rowLines = rows.map(markdownTableRow)
        return ([header, separator] + rowLines).joined(separator: "\n")
    }

    private static func markdownTableRow(_ cells: [SummaryText]) -> String {
        let renderedCells = cells.map { text in
            normalizedInlineMarkdown(text.text)
                .replacing("|", with: "\\|")
                .replacing("\n", with: "<br>")
        }
        return "| " + renderedCells.joined(separator: " | ") + " |"
    }

    private static func renderMarkdownActionItems(_ actionItems: [SummaryActionItem], heading: String) -> String? {
        let items = actionItems.compactMap(normalizedActionItem)

        guard !items.isEmpty else { return nil }
        let lines = items.map { item in
            let assignee = item.assignee.map { " (\($0))" } ?? ""
            return "- [ ] \(item.title)\(assignee)"
        }
        return (["## \(normalizedInlineMarkdown(heading))"] + lines).joined(separator: "\n")
    }

    static func normalizedActionItem(_ item: SummaryActionItem) -> (title: String, assignee: String?)? {
        guard let title = normalizedInlineMarkdown(item.title).nilIfBlank else { return nil }
        return (title, normalizedInlineMarkdown(item.assignee).nilIfBlank)
    }

    static func renderInlineHTML(_ markdown: String) -> String {
        guard let attributed = try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return escapedInlineHTML(markdown)
        }

        return attributed.runs.map { run in
            var html = escapedInlineHTML(String(attributed[run.range].characters))

            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) {
                    html = "<code>\(html)</code>"
                }
                if intent.contains(.stronglyEmphasized) {
                    html = "<strong>\(html)</strong>"
                }
                if intent.contains(.emphasized) {
                    html = "<em>\(html)</em>"
                }
                if intent.contains(.strikethrough) {
                    html = "<del>\(html)</del>"
                }
            }

            if let link = run.link, isSafeHTMLLink(link) {
                html = "<a href=\"\(escapeHTMLAttribute(link.absoluteString))\">\(html)</a>"
            }
            return html
        }
        .joined()
    }

    static func normalizedInlineMarkdown(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(#/!\[([^\]]*)\]\([^)]+\)/#) { match in
                String(match.1)
            }
    }

    private static func joinedChunks(_ chunks: [String]) -> String {
        chunks
            .joined(separator: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func clampedHeadingLevel(_ level: Int) -> Int {
        min(max(level, 3), 6)
    }

    private static func isSafeHTMLLink(_ link: URL) -> Bool {
        guard let scheme = link.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto"].contains(scheme)
    }

    private static func escapedInlineHTML(_ text: String) -> String {
        escapeHTML(text).replacing("\n", with: "<br>")
    }

    static func escapeHTMLAttribute(_ text: String) -> String {
        escapeHTML(text).replacing("\"", with: "&quot;")
    }

    static func escapeHTML(_ text: String) -> String {
        text
            .replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
    }
}
