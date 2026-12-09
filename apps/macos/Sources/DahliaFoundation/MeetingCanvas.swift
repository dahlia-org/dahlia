import Foundation

/// The Canvas an agent draws for one meeting, in the declarative `canvas/v1` notation.
///
/// Writers state the arrangement and meaning only; the app's bundled page decides layout and colors.
/// Every write is validated here, so a stored Canvas always decodes.
public struct MeetingCanvas: Equatable, Sendable {
    public static let pageWidth: CGFloat = 960

    public static let apiVersion = "canvas/v1"
    public static let maximumBlocks = 200
    public static let maximumBytes = 1024 * 1024
    public static let maximumOperations = 50
    public static let maximumTitleLength = 200
    public static let tones = ["accent", "positive", "caution", "critical", "muted"]

    public var title: String
    /// Top-level blocks in display order. Each is an object with a unique `id`.
    public var blocks: [JSONValue]

    /// Display-only conversion keeps legacy lists from expanding the stored or MCP payload past its size limit.
    public var displayBlocks: [JSONValue] {
        blocks.map(Self.normalizeStoredBlock)
    }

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
        guard let title = object["title"]?.stringValue, let storedBlocks = object["blocks"]?.arrayValue else {
            throw MeetingCanvasError("title must be a string and blocks an array")
        }
        let blocks = storedBlocks.map(Self.normalizeStoredBlock)
        for (index, block) in blocks.enumerated() {
            try Self.validate(block, at: "blocks[\(index)]")
        }
        guard Set(blocks.compactMap { $0.objectValue?["id"]?.stringValue }).count == blocks.count else {
            throw MeetingCanvasError("Block ids must be unique")
        }
        self.init(title: title, blocks: storedBlocks)
    }

    /// Retired list keys remain readable in saved canvases; new operations use only the current notation.
    private static func normalizeStoredBlock(_ block: JSONValue) -> JSONValue {
        guard var object = block.objectValue else { return block }
        if ["row", "grid"].contains(object["type"]?.stringValue ?? ""), let items = object["items"]?.arrayValue {
            object["items"] = .array(items.map(normalizeStoredBlock))
        }
        if object["type"]?.stringValue == "list", object["head"] != nil || object["ordered"] != nil,
           Set(object.keys).isSubset(of: ["type", "id", "head", "ordered", "items", "tone"]),
           object["head"].map({ $0.stringValue != nil }) ?? true,
           object["ordered"].map({ $0.boolValue != nil }) ?? true,
           let items = object["items"]?.arrayValue, !items.isEmpty, items.allSatisfy({ $0.stringValue != nil }) {
            let ordered = object.removeValue(forKey: "ordered")?.boolValue == true
            object["type"] = .string("card")
            object["text"] = .string(items.enumerated().map { index, item in
                "\(ordered ? "\(index + 1)." : "-") \(item.stringValue ?? "")"
            }.joined(separator: "\n"))
            object.removeValue(forKey: "items")
        }
        return .object(object)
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
            try Self.validate(block, at: "\(path).upsert")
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
