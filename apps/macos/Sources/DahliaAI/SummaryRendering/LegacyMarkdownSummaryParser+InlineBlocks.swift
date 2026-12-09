import DahliaFoundation
import Foundation

package extension LegacyMarkdownSummaryParser {
    static func parseInlineBlocks(_ text: String, context: SummaryRenderContext? = nil) -> [SummaryBlock] {
        let matches = obsidianImageEmbedRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else {
            let normalized = normalizedTextAndRefs(text)
            let paragraph = normalized.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return paragraph.isEmpty ? [] : [.paragraph(SummaryText(paragraph, transcriptRef: normalized.refs.first))]
        }

        var blocks: [SummaryBlock] = []
        var cursor = text.startIndex
        for match in matches {
            guard let fullRange = Range(match.range(at: 0), in: text),
                  let targetRange = Range(match.range(at: 1), in: text) else { continue }

            let prefix = String(text[cursor ..< fullRange.lowerBound])
            appendParagraph(prefix, to: &blocks)

            let target = String(text[targetRange])
            let caption = if let aliasRange = Range(match.range(at: 2), in: text) {
                String(text[aliasRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                ""
            }
            let normalizedCaption = normalizedTextAndRefs(caption)
            if let screenshotId = resolvedScreenshotId(for: target, context: context) {
                blocks.append(.image(
                    screenshotId: screenshotId,
                    caption: SummaryText(normalizedCaption.text, transcriptRef: normalizedCaption.refs.first)
                ))
            } else if !normalizedCaption.text.isEmpty {
                appendParagraph(caption, to: &blocks)
            }

            cursor = fullRange.upperBound
        }

        appendParagraph(String(text[cursor...]), to: &blocks)
        return blocks
    }

    static func normalizeInlineMarkdown(_ text: String) -> String {
        normalizedTextAndRefs(text).text
    }

    static func normalizedTextAndRefs(_ text: String) -> (text: String, refs: [TranscriptReference]) {
        let obsidianResult = replaceObsidianLinks(in: text)
        return (
            text: cleanupReferenceWhitespace(obsidianResult.text),
            refs: uniqueReferences(obsidianResult.refs)
        )
    }

    /// Generation validation needs the text outside references, before compatibility rendering can turn captions into prose.
    static func removingObsidianLinks(from text: String) -> String {
        [obsidianImageEmbedRegex, obsidianLinkRegex].reduce(text) { text, expression in
            expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
    }

    private static func replaceObsidianLinks(in text: String) -> (text: String, refs: [TranscriptReference]) {
        let matches = obsidianLinkRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return (text, []) }

        var refs: [TranscriptReference] = []
        var normalized = text
        for match in matches.reversed() {
            guard let fullRange = Range(match.range(at: 0), in: normalized),
                  let targetRange = Range(match.range(at: 1), in: normalized) else { continue }

            let target = String(normalized[targetRange])
            let alias = Range(match.range(at: 2), in: normalized).map { String(normalized[$0]) }
            let parsed = transcriptReference(for: target, alias: alias)
            if let ref = parsed.ref {
                refs.append(ref)
            }
            let replacement = if let ref = parsed.ref, parsed.replacement == ref.time {
                ""
            } else {
                parsed.replacement
            }
            normalized.replaceSubrange(fullRange, with: replacement)
        }

        return (normalized, Array(refs.reversed()))
    }

    private static let obsidianImageEmbedRegex = regularExpression(
        #"\!\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#
    )

    private static let obsidianLinkRegex = regularExpression(
        #"(?<!!)\[\[([^\]|]+)(?:\|([^\]]+))?\]\]"#
    )

    internal static func regularExpression(_ pattern: String) -> NSRegularExpression {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            preconditionFailure("Invalid static regular expression: \(pattern)")
        }
        return expression
    }

    internal static func bodyWithoutFrontmatter(_ markdown: String) -> String {
        let lines = markdown.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let closingIndex = lines.dropFirst().firstIndex(where: {
                  $0.trimmingCharacters(in: .whitespaces) == "---"
              }) else {
            return markdown
        }

        let bodyStart = lines.index(after: closingIndex)
        guard bodyStart < lines.endIndex else { return "" }
        return lines[bodyStart...].joined(separator: "\n")
    }

}
