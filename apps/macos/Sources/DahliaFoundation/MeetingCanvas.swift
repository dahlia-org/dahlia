import Foundation
import JavaScriptCore

/// A complete kumu canvas/v1 snapshot. The viewer and MCP use the same source without re-encoding it on MainActor.
public struct MeetingCanvas: Equatable, Sendable {
    public static let maximumBytes = 1024 * 1024
    public let source: String
    public let title: String
    public let nodeIDs: [String]
    public let groupIDs: [String]

    public init() {
        source = #"{"apiVersion":"canvas/v1","kind":"canvas","name":"","nodes":[]}"#
        title = ""
        nodeIDs = []
        groupIDs = []
    }

    public init(data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw MeetingCanvasError("canvas must be at most 1048576 bytes") }
        guard let object = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              object["apiVersion"]?.stringValue == "canvas/v1", object["kind"]?.stringValue == "canvas",
              let name = object["name"]?.stringValue, let nodes = object["nodes"]?.arrayValue else {
            throw MeetingCanvasError("Expected a kumu canvas/v1 object with kind canvas, name and nodes")
        }
        let groups = object["groups"]?.arrayValue ?? []
        let edges = object["edges"]?.arrayValue ?? []
        guard nodes.count + groups.count <= 200, edges.count <= 400 else {
            throw MeetingCanvasError("Use at most 200 nodes and groups combined and 400 edges")
        }
        try Self.rejectUnknownIcons(.array(nodes), at: "canvas.nodes")
        source = String(decoding: data, as: UTF8.self)
        title = name
        nodeIDs = nodes.compactMap { $0.objectValue?["id"]?.stringValue }
        groupIDs = groups.compactMap { $0.objectValue?["id"]?.stringValue }
    }

    /// Run the same compiler as the viewer before opening the SQLite write transaction.
    public func validate() throws {
        guard let url = Bundle.dahliaFoundation.url(forResource: "canvas-check.global", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8), let context = JSContext()
        else { throw MeetingCanvasError("The Canvas checker is missing from the app.") }
        context.evaluateScript(script)
        guard context.exception == nil, let check = context.evaluateScript("""
        source => {
          const out = {};
          DahliaDocuments.checkCanvas(JSON.parse(source))
            .then(error => { out.error = error; }, error => { out.error = String(error); });
          return out;
        }
        """), let result = check.call(withArguments: [source]), context.exception == nil,
        let error = result.forProperty("error"), !error.isUndefined
        else { throw MeetingCanvasError("The Canvas checker failed.") }
        if !error.isNull { throw MeetingCanvasError(error.toString()) }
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

private extension MeetingCanvas {
    static let iconNames: Set<String> = {
        guard let url = Bundle.dahliaFoundation.url(forResource: "CanvasIcons", withExtension: "json"),
              let names = try? JSONDecoder().decode([String].self, from: Data(contentsOf: url)) else {
            preconditionFailure("Missing Canvas icon names")
        }
        return Set(names)
    }()

    /// The window draws only the bundled Tabler set; kumu would fetch any other Iconify icon from the network.
    static func rejectUnknownIcons(_ value: JSONValue, at path: String) throws {
        switch value {
        case let .object(object):
            // A code element's `json` is the text it shows.
            let isCode = object["type"]?.stringValue == "code"
            for key in object.keys.sorted() where !(isCode && key == "json") {
                let child = object[key] ?? .null
                if key == "icon", let name = child.stringValue {
                    guard name.hasPrefix("tabler:"), iconNames.contains(String(name.dropFirst("tabler:".count))) else {
                        throw MeetingCanvasError("\(path).icon: \"\(name)\" is not a bundled icon (Tabler icons only, such as tabler:database)")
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
}
