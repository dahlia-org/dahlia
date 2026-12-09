import Foundation
import libxml2

/// A text-only projection: the HTML parser never renders or loads linked resources.
package actor CalendarEventHoverPreviewWorker {
    package init() {}
    package static let maximumInputBytes = 64 * 1024
    package static let maximumOutputCharacters = 4096
    private static let htmlTags: Set = [
        "a", "b", "blockquote", "body", "br", "code", "del", "div", "em", "font", "h1", "h2", "h3", "h4", "h5", "h6",
        "head", "hr", "html", "i", "iframe", "img", "li", "link", "meta", "object", "ol", "p", "pre", "script", "span",
        "strong", "style", "table", "tbody", "td", "th", "thead", "tr", "u", "ul",
    ]

    package func description(from description: String) -> String {
        guard !Task.isCancelled else { return "" }
        let source = String(decoding: description.utf8.prefix(Self.maximumInputBytes), as: UTF8.self)
        let isHTML = source.contains("<!--") || source.matches(of: #/<\s*\/?\s*([A-Za-z][A-Za-z0-9]*)\b[^>]*>/#)
            .contains { Self.htmlTags.contains($0.1.lowercased()) }
        let text: String
        if isHTML {
            let options = Int32(HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue)
            guard let document = source.withCString({
                htmlReadMemory($0, Int32(source.utf8.count), nil, "UTF-8", options)
            }) else { return "" }
            defer { xmlFreeDoc(document) }
            var extractor = TextExtractor()
            extractor.appendNodes(xmlDocGetRootElement(document))
            text = extractor.text
        } else {
            text = String(source.prefix(Self.maximumOutputCharacters))
        }
        guard !Task.isCancelled else { return "" }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.indices
            .filter { !lines[$0].isEmpty || ($0 > 0 && !lines[$0 - 1].isEmpty) }
            .map { lines[$0] }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
            // Keep a ninth line so SwiftUI can show truncation at its eight-line display limit.
            .prefix(9)
            .joined(separator: "\n")
    }

    private struct TextExtractor {
        private static let hiddenTags: Set = ["head", "script", "style", "iframe", "object", "template"]
        private static let blockTags: Set = [
            "blockquote", "div", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "li", "ol", "pre", "table", "tr", "ul",
        ]
        package private(set) var text = ""
        private var characterCount = 0
        private var pendingLineBreaks = 0

        package mutating func appendNodes(_ first: xmlNodePtr?) {
            var current = first
            while let node = current, characterCount < maximumOutputCharacters, !Task.isCancelled {
                current = node.pointee.next
                if node.pointee.type == XML_TEXT_NODE || node.pointee.type == XML_CDATA_SECTION_NODE {
                    if let content = node.pointee.content {
                        append(String(decodingCString: content, as: UTF8.self))
                    }
                } else if node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name {
                    let tag = String(decodingCString: name, as: UTF8.self).lowercased()
                    guard !Self.hiddenTags.contains(tag) else { continue }
                    let boundary = if tag == "p" {
                        2
                    } else if Self.blockTags.contains(tag) {
                        1
                    } else {
                        0
                    }
                    pendingLineBreaks = max(pendingLineBreaks, boundary)
                    if tag == "br" { append("\n") }
                    appendNodes(node.pointee.children)
                    pendingLineBreaks = max(pendingLineBreaks, boundary)
                    if tag == "td" || tag == "th" { append("\t") }
                }
            }
        }

        private mutating func append(_ value: String) {
            guard !value.isEmpty else { return }
            if pendingLineBreaks > 0 {
                guard !value.allSatisfy({ $0 == " " || $0 == "\t" }) else { return }
                // Adjacent and nested block boundaries express a minimum, rather than additive, break count.
                if !text.isEmpty {
                    appendLiteral(String(repeating: "\n", count: pendingLineBreaks))
                }
                pendingLineBreaks = 0
            }
            appendLiteral(value)
        }

        private mutating func appendLiteral(_ value: String) {
            let prefix = value.prefix(maximumOutputCharacters - characterCount)
            text += prefix
            characterCount += prefix.count
        }
    }
}
