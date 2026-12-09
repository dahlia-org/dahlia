import DahliaFoundation
import Foundation

extension SummaryShareRenderer {
    static func renderHTML(
        document: SummaryDocument,
        actionItemsHeading: String,
        destination: Destination,
        screenshotsByID: [UUID: MeetingScreenshotRecord]
    ) -> String {
        var chunks: [String] = []

        if let title = normalizedInlineMarkdown(document.title).nilIfBlank {
            chunks.append(renderHTMLHeading(title, level: 1, destination: destination))
        }

        chunks.append(contentsOf: document.sections.compactMap { section in
            renderHTMLSection(section, destination: destination, screenshotsByID: screenshotsByID)
        })

        if let actionItems = renderHTMLActionItems(
            document.actionItems,
            heading: actionItemsHeading,
            destination: destination
        ) {
            chunks.append(actionItems)
        }

        let body = joinHTMLBlocks(chunks, destination: destination)
        return """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"></head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    private static func renderHTMLSection(
        _ section: SummarySection,
        destination: Destination,
        screenshotsByID: [UUID: MeetingScreenshotRecord]
    ) -> String? {
        var chunks: [String] = []

        if let heading = normalizedInlineMarkdown(section.heading).nilIfBlank {
            chunks.append(renderHTMLHeading(heading, level: 2, destination: destination))
        }

        chunks.append(contentsOf: section.blocks.compactMap { block in
            renderHTMLBlock(block, destination: destination, screenshotsByID: screenshotsByID)
        })
        guard !chunks.isEmpty else { return nil }

        let body = joinHTMLBlocks(chunks, destination: destination)
        switch destination {
        case .googleDocs:
            return "<section>\n\(body)\n</section>"
        case .slack:
            return body
        }
    }

    private static func renderHTMLBlock(
        _ block: SummaryBlock,
        destination: Destination,
        screenshotsByID: [UUID: MeetingScreenshotRecord]
    ) -> String? {
        switch block.content {
        case let .paragraph(text):
            htmlParagraph(text.text, destination: destination)
        case let .bulletedList(items):
            htmlList(items.map(\.text), kind: .bulleted)
        case let .numberedList(items):
            htmlList(items.map(\.text), kind: .numbered)
        case let .checklist(items):
            htmlChecklist(items)
        case let .quote(text):
            htmlParagraph(text.text, destination: destination).map { "<blockquote>\($0)</blockquote>" }
        case let .code(_, content):
            content.text.nilIfBlank.map { "<pre><code>\(escapeHTML($0))</code></pre>" }
        case let .image(screenshotID, caption):
            renderHTMLImage(
                screenshotID: screenshotID,
                caption: caption.text,
                destination: destination,
                screenshotsByID: screenshotsByID
            )
        case let .heading(level, content):
            normalizedInlineMarkdown(content.text).nilIfBlank.map {
                let headingLevel = destination == .googleDocs ? clampedHeadingLevel(level) : level
                return renderHTMLHeading($0, level: headingLevel, destination: destination)
            }
        case let .table(headers, rows):
            renderHTMLTable(headers: headers, rows: rows, destination: destination)
        }
    }

    private static func renderHTMLImage(
        screenshotID: UUID,
        caption: String,
        destination: Destination,
        screenshotsByID: [UUID: MeetingScreenshotRecord]
    ) -> String? {
        let normalizedCaption = normalizedInlineMarkdown(caption).nilIfBlank
        let captionHTML = normalizedCaption.map { "<em>\(renderInlineHTML($0))</em>" }

        guard destination == .googleDocs else { return captionHTML }

        guard let screenshot = screenshotsByID[screenshotID],
              let bytes = screenshot.imageData,
              let encodedImage = GoogleDocsImageEncoder.encode(bytes) else {
            return captionHTML.map { "<p>\($0)</p>" }
        }

        let source = "data:image/jpeg;base64,\(encodedImage.data.base64EncodedString())"
        let alt = normalizedCaption.map { " alt=\"\(escapeHTMLAttribute($0))\"" } ?? ""
        let image = "<img src=\"\(source)\"\(alt)>"
        guard let captionHTML else { return image }
        return "<figure>\n\(image)\n<figcaption>\(captionHTML)</figcaption>\n</figure>"
    }

    private static func htmlParagraph(_ text: String, destination: Destination) -> String? {
        guard let text = normalizedInlineMarkdown(text).nilIfBlank else { return nil }
        let html = renderInlineHTML(text)
        switch destination {
        case .googleDocs:
            return "<p>\(html)</p>"
        case .slack:
            return html
        }
    }

    private static func htmlList(
        _ items: [String],
        kind: HTMLListKind
    ) -> String? {
        let renderedItems = items.compactMap { item -> String? in
            normalizedInlineMarkdown(item).nilIfBlank.map(renderInlineHTML)
        }
        guard !renderedItems.isEmpty else { return nil }
        return wrapHTMLList(renderedItems.map { "<li>\($0)</li>" }, element: kind.element)
    }

    private static func htmlChecklist(_ items: [SummaryBlock.ChecklistItem]) -> String? {
        let renderedItems = items.compactMap { item -> String? in
            normalizedInlineMarkdown(item.text.text).nilIfBlank.map(renderInlineHTML)
        }
        guard !renderedItems.isEmpty else { return nil }
        return wrapHTMLList(renderedItems.map { "<li>\($0)</li>" }, element: "ul")
    }

    private static func wrapHTMLList(_ renderedItems: [String], element: String) -> String {
        "<\(element)>\n\(renderedItems.joined(separator: "\n"))\n</\(element)>"
    }

    private static func renderHTMLTable(
        headers: [SummaryText],
        rows: [[SummaryText]],
        destination: Destination
    ) -> String? {
        guard !headers.isEmpty else { return nil }

        switch destination {
        case .googleDocs:
            let headerCells = headers.map { "<th>\(renderInlineHTML(normalizedInlineMarkdown($0.text)))</th>" }
            let rowHTML = rows.map { row in
                let cells = row.map { "<td>\(renderInlineHTML(normalizedInlineMarkdown($0.text)))</td>" }
                return "<tr>\(cells.joined())</tr>"
            }
            return """
            <table>
            <thead><tr>\(headerCells.joined())</tr></thead>
            <tbody>
            \(rowHTML.joined(separator: "\n"))
            </tbody>
            </table>
            """
        case .slack:
            let header = headers.map { renderInlineHTML(normalizedInlineMarkdown($0.text)) }.joined(separator: " | ")
            let rowLines = rows.map { row in
                row.map { renderInlineHTML(normalizedInlineMarkdown($0.text)) }.joined(separator: " | ")
            }
            return ([header] + rowLines).joined(separator: "<br>\n")
        }
    }

    private static func renderHTMLActionItems(
        _ actionItems: [SummaryActionItem],
        heading: String,
        destination: Destination
    ) -> String? {
        let items = actionItems.compactMap(normalizedActionItem)
        guard !items.isEmpty else { return nil }

        let renderedItems = items.map { item in
            let assignee = item.assignee.map { " (\(renderInlineHTML($0)))" } ?? ""
            return "\(renderInlineHTML(item.title))\(assignee)"
        }
        let heading = renderHTMLHeading(normalizedInlineMarkdown(heading), level: 2, destination: destination)

        switch destination {
        case .googleDocs:
            let list = wrapHTMLList(renderedItems.map { "<li>\($0)</li>" }, element: "ul")
            return "<section>\n\(heading)\n\(list)\n</section>"
        case .slack:
            let list = wrapHTMLList(renderedItems.map { "<li>\($0)</li>" }, element: "ul")
            return joinHTMLBlocks([heading, list], destination: destination)
        }
    }

    private static func renderHTMLHeading(_ markdown: String, level: Int, destination: Destination) -> String {
        let html = renderInlineHTML(markdown)
        switch destination {
        case .googleDocs:
            let element = "h\(level)"
            return "<\(element)>\(html)</\(element)>"
        case .slack:
            switch level {
            case 1:
                return "<strong><em>\(html)</em></strong>"
            case 2:
                return "<strong><u>\(html)</u></strong>"
            case 3:
                return "<strong>\(html)</strong>"
            default:
                return html
            }
        }
    }

    private static func joinHTMLBlocks(_ blocks: [String], destination: Destination) -> String {
        switch destination {
        case .googleDocs:
            return blocks.joined(separator: "\n")
        case .slack:
            guard let first = blocks.first else { return "" }
            var html = first
            var previousBlock = first
            for block in blocks.dropFirst() {
                let separator = previousBlock.hasSuffix("</ul>") || previousBlock.hasSuffix("</ol>") ? "<br>\n" : "<br><br>\n"
                html.append(separator)
                html.append(block)
                previousBlock = block
            }
            return html
        }
    }

}
