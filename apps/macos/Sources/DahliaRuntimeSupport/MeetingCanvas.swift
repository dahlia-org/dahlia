import Foundation

/// The Canvas an agent draws for one meeting, in the declarative `canvas/v1` notation.
///
/// Writers state the arrangement and meaning only; the app's bundled page decides layout and colors.
/// Every write is validated here, so a stored Canvas always decodes.
public struct MeetingCanvas: Equatable, Sendable {
    public static let apiVersion = "canvas/v1"
    public static let maximumBlocks = 200
    public static let maximumBytes = 1024 * 1024
    public static let maximumOperations = 50
    public static let maximumTitleLength = 200
    public static let tones = ["accent", "positive", "caution", "critical", "muted"]
    public static var types: [String] { components.keys.sorted() }

    /// Keys each component accepts besides `type` (and `id` at the top level).
    static let components: [String: (required: Set<String>, optional: Set<String>)] = [
        "text": (["text"], ["tone"]),
        "label": (["text"], ["tone"]),
        "card": ([], ["head", "text", "tone"]),
        "list": (["items"], ["head", "ordered", "tone"]),
        "stat": (["value"], ["unit", "label", "tone"]),
        "table": (["rows"], ["header"]),
        "code": (["text"], ["title"]),
        "row": (["items"], []),
        "grid": (["items"], ["cols"]),
        "html": (["html"], ["height"]),
    ]

    public var title: String
    /// Top-level blocks in display order. Each is an object with a unique `id`.
    public var blocks: [JSONValue]

    public init(title: String = "", blocks: [JSONValue] = []) {
        self.title = title
        self.blocks = blocks
    }

    public var blockIDs: [String] {
        blocks.compactMap { $0.objectValue?["id"]?.stringValue }
    }

    /// Decodes and validates a stored Canvas.
    public init(data: Data) throws {
        guard let object = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue else {
            throw MeetingCanvasError("The Canvas must be a JSON object")
        }
        if let key = Set(object.keys).subtracting(["apiVersion", "title", "blocks"]).min() {
            throw MeetingCanvasError("Unknown key \"\(key)\"")
        }
        guard object["apiVersion"]?.stringValue == Self.apiVersion else {
            throw MeetingCanvasError("apiVersion must be \(Self.apiVersion)")
        }
        guard let title = object["title"]?.stringValue, let blocks = object["blocks"]?.arrayValue else {
            throw MeetingCanvasError("title must be a string and blocks an array")
        }
        for (index, block) in blocks.enumerated() {
            try Self.validate(block, at: "blocks[\(index)]", topLevel: true)
        }
        guard Set(blocks.compactMap { $0.objectValue?["id"]?.stringValue }).count == blocks.count else {
            throw MeetingCanvasError("Block ids must be unique")
        }
        self.init(title: title, blocks: blocks)
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(JSONValue.object([
            "apiVersion": .string(Self.apiVersion), "title": .string(title), "blocks": .array(blocks),
        ]))
        guard data.count <= Self.maximumBytes else {
            throw MeetingCanvasError("The Canvas would exceed \(Self.maximumBytes) bytes; delete or shorten blocks")
        }
        return data
    }

    /// Applies `update_meeting_canvas` operations in order. A thrown error leaves a partial result; callers discard it.
    public mutating func apply(_ operations: [JSONValue]) throws {
        guard (1 ... Self.maximumOperations).contains(operations.count) else {
            throw MeetingCanvasError("operations must contain 1 to \(Self.maximumOperations) items")
        }
        for (index, operation) in operations.enumerated() {
            try apply(operation, at: "operations[\(index)]")
        }
        guard blocks.count <= Self.maximumBlocks else {
            throw MeetingCanvasError("The Canvas would have more than \(Self.maximumBlocks) blocks")
        }
    }

    private mutating func apply(_ operation: JSONValue, at path: String) throws {
        guard let object = operation.objectValue else { throw MeetingCanvasError("\(path): must be an object") }
        let keys = Set(object.keys)
        if let block = object["upsert"] {
            if let key = keys.subtracting(["upsert", "after", "before"]).min() {
                throw MeetingCanvasError("\(path): unknown key \"\(key)\"")
            }
            guard !(keys.contains("after") && keys.contains("before")) else {
                throw MeetingCanvasError("\(path): use either after or before")
            }
            try Self.validate(block, at: "\(path).upsert", topLevel: true)
            let id = block.objectValue?["id"]?.stringValue ?? ""
            let anchorKey = keys.contains("after") ? "after" : keys.contains("before") ? "before" : nil
            let anchor = try anchorKey.map { key in
                guard let anchor = object[key]?.stringValue, anchor != id, blockIDs.contains(anchor) else {
                    throw MeetingCanvasError("\(path).\(key): no other block has this id")
                }
                return anchor
            }
            let existing = blockIDs.firstIndex(of: id)
            guard let anchorKey, let anchor else {
                if let existing { blocks[existing] = block } else { blocks.append(block) }
                return
            }
            if let existing { blocks.remove(at: existing) }
            let position = blockIDs.firstIndex(of: anchor) ?? blocks.endIndex
            blocks.insert(block, at: anchorKey == "after" ? position + 1 : position)
        } else if let id = object["delete"] {
            guard keys == ["delete"], let id = id.stringValue else {
                throw MeetingCanvasError("\(path): delete takes a block id and no other keys")
            }
            blocks.removeAll { $0.objectValue?["id"]?.stringValue == id }
        } else if let title = object["title"] {
            guard keys == ["title"], let title = title.stringValue, title.count <= Self.maximumTitleLength else {
                throw MeetingCanvasError("\(path): title takes a string of at most \(Self.maximumTitleLength) characters and no other keys")
            }
            self.title = title
        } else {
            throw MeetingCanvasError("\(path): each operation needs upsert, delete, or title")
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func validate(_ block: JSONValue, at path: String, topLevel: Bool) throws {
        guard let object = block.objectValue else { throw MeetingCanvasError("\(path): must be an object") }
        guard let type = object["type"]?.stringValue, let spec = components[type] else {
            throw MeetingCanvasError("\(path): type must be one of \(types.joined(separator: ", "))")
        }
        let location = "\(path) (\(type))"
        func fail(_ message: String) -> MeetingCanvasError { MeetingCanvasError("\(location): \(message)") }
        let allowed = spec.required.union(spec.optional).union(topLevel ? ["type", "id"] : ["type"])
        if let key = Set(object.keys).subtracting(allowed).min() {
            throw fail(key == "id" ? "only top-level blocks have an id" : "unknown key \"\(key)\"")
        }
        if let key = spec.required.sorted().first(where: { object[$0] == nil }) { throw fail("missing \"\(key)\"") }
        if topLevel {
            guard let id = object["id"]?.stringValue, (1 ... 64).contains(id.count),
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
                throw fail("id must be 1 to 64 letters, digits, - or _")
            }
        } else if ["row", "grid", "html"].contains(type) {
            throw fail("row, grid, and html are top-level blocks only")
        }
        if type == "card", object["head"] == nil, object["text"] == nil { throw fail("needs head or text") }
        for (key, value) in object.sorted(by: { $0.key < $1.key }) where key != "type" && key != "id" {
            switch key {
            case "tone":
                guard let tone = value.stringValue, tones.contains(tone) else {
                    throw fail("tone must be one of \(tones.joined(separator: ", "))")
                }
            case "ordered", "header":
                guard value.boolValue != nil else { throw fail("\(key) must be a boolean") }
            case "cols":
                guard let cols = value.intValue, (1 ... 4).contains(cols) else { throw fail("cols must be an integer from 1 to 4") }
            case "height":
                guard let height = value.intValue, (40 ... 1200).contains(height) else {
                    throw fail("height must be an integer from 40 to 1200")
                }
            case "rows":
                let rows = value.arrayValue?.map { $0.arrayValue ?? [] } ?? []
                let width = rows.first?.count ?? 0
                guard width > 0, rows.allSatisfy({ $0.count == width && $0.allSatisfy { $0.stringValue != nil } }) else {
                    throw fail("rows must be a non-empty array of rows of strings, each with the same number of cells")
                }
            case "items" where type == "list":
                guard let items = value.arrayValue, !items.isEmpty, items.allSatisfy({ $0.stringValue != nil }) else {
                    throw fail("items must be a non-empty array of strings")
                }
            case "items":
                let maximum = type == "row" ? 6 : 24
                guard let items = value.arrayValue, (1 ... maximum).contains(items.count) else {
                    throw fail("items must be an array of 1 to \(maximum) components")
                }
                for (index, item) in items.enumerated() {
                    try validate(item, at: "\(path).items[\(index)]", topLevel: false)
                }
            default:
                guard value.stringValue != nil else { throw fail("\(key) must be a string") }
            }
        }
    }
}

public struct MeetingCanvasError: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Tells the app that a helper changed one meeting's Canvas. Distinct from the Workspace notification, which rebuilds
/// every sidebar observation and is too heavy for updates that arrive every few seconds.
public enum DahliaMeetingCanvasChangeNotification {
    public static func name(meetingID: UUID) -> Notification.Name {
        Notification.Name("com.dahlia.canvas.changed." + meetingID.uuidString.lowercased())
    }

    public static func post(meetingID: UUID) {
        DistributedNotificationCenter.default().postNotificationName(
            name(meetingID: meetingID), object: nil, userInfo: nil, deliverImmediately: true
        )
    }
}
