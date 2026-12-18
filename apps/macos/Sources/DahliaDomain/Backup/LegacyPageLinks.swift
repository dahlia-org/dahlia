import DahliaFoundation
import Foundation

/// Preserve internal links when restoring backups with legacy pages under new IDs.
package enum LegacyPageLinks {
    // kumu's markup: escapes, ***red***, **bold**, {32:large}, `code`, [name](url), <br>.
    // swiftlint:disable:next force_try
    static let markup = try! NSRegularExpression(
        pattern: #"\\([\\*`\[\]<{}])|\*\*\*(.+?)\*\*\*|\*\*(.+?)\*\*|\{(\d+(?:\.\d+)?):(.+?)\}|`([^`]+)`|\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)|<br>"#
    )

    package static func pageLinks(in page: JSONValue) -> [String] {
        var targets: [String] = []
        _ = remappingPageLinks(in: page) { target in
            targets.append(target)
            return target
        }
        return targets
    }

    /// Rewrites Markdown page targets, preserving external links, literal IDs, and code.
    package static func remappingPageLinks(in page: JSONValue, using transform: (String) -> String) -> JSONValue {
        guard var object = page.objectValue else { return page }
        let type = object["type"]?.stringValue ?? "page"
        let textFields: [String] = switch type {
        case "page", "blank": ["citation"]
        case "text", "tag": ["text"]
        case "card": ["text", "items"]
        case "arrow": ["label"]
        case "list": ["items"]
        case "table": ["rows"]
        case "flow": ["nodes", "edges"]
        default: []
        }
        for key in textFields {
            if let value = object[key] { object[key] = remappingText(in: value, using: transform) }
        }
        let children = ["row", "stack", "grid", "frame"].contains(type) ? "items" : "body"
        if let items = object[children]?.arrayValue {
            object[children] = .array(items.map { remappingPageLinks(in: $0, using: transform) })
        }
        if let areas = object["areas"]?.objectValue {
            object["areas"] = .object(areas.mapValues { elements in
                guard let items = elements.arrayValue else { return elements }
                return .array(items.map { remappingPageLinks(in: $0, using: transform) })
            })
        }
        return .object(object)
    }

    /// Rich-text collections: card/list item text, table cells, and flow text/labels. Titles are literal.
    private static func remappingText(in value: JSONValue, using transform: (String) -> String) -> JSONValue {
        switch value {
        case let .string(string): return .string(remappingMarkupLinks(in: string, using: transform))
        case let .array(items): return .array(items.map { remappingText(in: $0, using: transform) })
        case var .object(object):
            for key in ["text", "label"] {
                if let value = object[key] { object[key] = remappingText(in: value, using: transform) }
            }
            return .object(object)
        default: return value
        }
    }

    private static func remappingMarkupLinks(in string: String, using transform: (String) -> String) -> String {
        var result = string
        for match in matches(in: string).reversed() {
            if let target = group(8, of: match, in: string), target.hasPrefix("#page_"),
               let range = Range(match.range(at: 8), in: result) {
                result.replaceSubrange(range, with: "#" + transform(String(target.dropFirst())))
            } else {
                // Bold, accent, and sized runs contain markup; escapes, link labels, and inline code do not.
                for index in [2, 3, 5] {
                    if let inner = group(index, of: match, in: string), let range = Range(match.range(at: index), in: result) {
                        result.replaceSubrange(range, with: remappingMarkupLinks(in: inner, using: transform))
                        break
                    }
                }
            }
        }
        return result
    }

    static func matches(in string: String) -> [NSTextCheckingResult] {
        markup.matches(in: string, range: NSRange(string.startIndex..., in: string))
    }

    static func group(_ index: Int, of match: NSTextCheckingResult, in string: String) -> String? {
        Range(match.range(at: index), in: string).map { String(string[$0]) }
    }
}
