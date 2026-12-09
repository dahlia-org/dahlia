import Foundation

public struct SlidesNotationError: Error, Equatable, CustomStringConvertible {
    public let message: String
    public var description: String { message }

    public init(_ message: String) {
        self.message = message
    }

    public init(message: String) {
        self.message = message
    }
}

/// The kumu page notation (`slides/v1`) that artifacts of kind `slides` store.
///
/// A page is a kumu page file without `apiVersion` and `kind`. kumu itself checks it (``SlidesBuildCheck``), the
/// same build the slides window draws with; Dahlia adds only the keys a stored page cannot have.
public enum SlidesNotation {
    public static let apiVersion = "slides/v1"
    /// The Tabler icon names the slides page bundles, generated with its icon data by `pnpm documents:build`.
    public static let iconNames: Set<String> = {
        guard let url = Bundle.dahliaFoundation.url(forResource: "SlidesIcons", withExtension: "json"),
              let names = try? JSONDecoder().decode([String].self, from: Data(contentsOf: url)) else {
            preconditionFailure("Missing slides icon names")
        }
        return Set(names)
    }()

    // kumu's markup: escapes, ***red***, **bold**, {32:large}, `code`, [name](url), <br>.
    // swiftlint:disable:next force_try
    static let markup = try! NSRegularExpression(
        pattern: #"\\([\\*`\[\]<{}])|\*\*\*(.+?)\*\*\*|\*\*(.+?)\*\*|\{(\d+(?:\.\d+)?):(.+?)\}|`([^`]+)`|\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)|<br>"#
    )

    public static func validatePage(_ page: JSONValue, header: JSONValue, check: SlidesBuildCheck, at path: String) throws {
        guard let object = page.objectValue else { throw SlidesNotationError("\(path): a page must be an object") }
        if let key = ["apiVersion", "kind", "id"].first(where: { object[$0] != nil }) {
            throw SlidesNotationError("\(path): unknown key \"\(key)\" (a stored page has no file header and no id)")
        }
        try rejectFileKeys(page, at: path)
        if let error = try check.check(header: header, page: page) {
            // kumu names the place from the page ("page.body[0].fill: …"); put it under the operation's path.
            throw SlidesNotationError(error.hasPrefix("page.") || error.hasPrefix("page（") ? path + error.dropFirst(4) : "\(path): \(error)")
        }
        try rejectUnknownIcons(page, at: path)
    }

    public static func validateHeader(_ header: JSONValue, check: SlidesBuildCheck, at path: String) throws {
        guard let object = header.objectValue else { throw SlidesNotationError("\(path): the header must be an object") }
        if let key = object.keys.sorted().first(where: { !["theme", "authorNotes"].contains($0) }) {
            throw SlidesNotationError("\(path): unknown key \"\(key)\" (allowed: authorNotes, theme)")
        }
        if let theme = object["theme"], theme.stringValue == nil {
            throw SlidesNotationError("\(path).theme: must be a string")
        }
        // The theme name and notes are checked by building a page with them.
        if let error = try check.check(header: header, page: .object(["title": .string("-")])) {
            throw SlidesNotationError("\(path): \(error)")
        }
    }

    public static func imageSources(in page: JSONValue) -> [(path: String, value: String)] {
        var sources: [(path: String, value: String)] = []
        func visit(_ element: JSONValue, at path: String) {
            guard let object = element.objectValue else { return }
            let type = object["type"]?.stringValue
            if type == "image", let src = object["src"]?.stringValue { sources.append(("\(path).src", src)) }
            if type == "card", let image = object["image"]?.stringValue { sources.append(("\(path).image", image)) }
            for (index, item) in (object["items"]?.arrayValue ?? []).enumerated() {
                if type == "list", let image = item.objectValue?["image"]?.stringValue {
                    sources.append(("\(path).items[\(index)].image", image))
                } else if ["row", "stack", "grid", "frame"].contains(type) {
                    visit(item, at: "\(path).items[\(index)]")
                }
            }
        }
        let object = page.objectValue ?? [:]
        if let src = object["background"]?.objectValue?["src"]?.stringValue { sources.append(("background.src", src)) }
        for (index, element) in (object["body"]?.arrayValue ?? []).enumerated() {
            visit(element, at: "body[\(index)]")
        }
        for (name, elements) in (object["areas"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            for (index, element) in (elements.arrayValue ?? []).enumerated() {
                visit(element, at: "areas.\(name)[\(index)]")
            }
        }
        return sources
    }

    public static func pageLinks(in page: JSONValue) -> [String] {
        var targets: [String] = []
        _ = remappingPageLinks(in: page) { target in
            targets.append(target)
            return target
        }
        return targets
    }

    /// Rewrites Markdown page targets, preserving external links, literal IDs, and code.
    public static func remappingPageLinks(in page: JSONValue, using transform: (String) -> String) -> JSONValue {
        guard var object = page.objectValue else { return page }
        let type = object["type"]?.stringValue ?? "page"
        let textFields: [String] = switch type {
        case "page", "blank": ["source"]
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

    /// The window draws only the bundled Tabler set; kumu would fetch any other Iconify icon from the network.
    private static func rejectUnknownIcons(_ value: JSONValue, at path: String) throws {
        switch value {
        case let .object(object):
            // A code element's `json` is the text it shows.
            let isCode = object["type"]?.stringValue == "code"
            for key in object.keys.sorted() where !(isCode && key == "json") {
                let child = object[key] ?? .null
                if key == "icon", let name = child.stringValue {
                    guard name.hasPrefix("tabler:"), iconNames.contains(String(name.dropFirst("tabler:".count))) else {
                        throw SlidesNotationError("\(path).icon: \"\(name)\" is not a bundled icon (Tabler icons only, such as tabler:database)")
                    }
                } else {
                    try rejectUnknownIcons(child, at: "\(path).\(key)")
                }
            }
        case let .array(items):
            for (index, item) in items.enumerated() {
                try rejectUnknownIcons(item, at: "\(path)[\(index)]")
            }
        default: break
        }
    }

    /// `raw` is Google Slides arguments, and `apiVersion`/`kind` are file headers; none belongs inside a stored page.
    private static func rejectFileKeys(_ value: JSONValue, at path: String) throws {
        switch value {
        case let .object(object):
            if let key = ["raw", "apiVersion", "kind"].first(where: { object[$0] != nil }) {
                throw SlidesNotationError("\(path): unknown key \"\(key)\"")
            }
            let isCode = object["type"]?.stringValue == "code"
            for key in object.keys.sorted() where !(isCode && key == "json") {
                try rejectFileKeys(object[key] ?? .null, at: "\(path).\(key)")
            }
        case let .array(items):
            for (index, item) in items.enumerated() {
                try rejectFileKeys(item, at: "\(path)[\(index)]")
            }
        default: break
        }
    }

    static func matches(in string: String) -> [NSTextCheckingResult] {
        markup.matches(in: string, range: NSRange(string.startIndex..., in: string))
    }

    static func group(_ index: Int, of match: NSTextCheckingResult, in string: String) -> String? {
        Range(match.range(at: index), in: string).map { String(string[$0]) }
    }
}
