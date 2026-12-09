import CoreGraphics
import Foundation

/// The bundled WebContent-to-native protocol. Malformed or unknown events never reach feature actions.
package enum WebSurfaceMessage: Equatable, Sendable {
    case ready
    case presented(Int)
    case requestPage(earlier: Bool)
    case viewport(sequence: Int, following: Bool, anchorID: String?, offset: Double)
    case copy(String)
    case openThread(String)
    case stopThread(String)
    case decide(thread: String, request: String, action: Int)
    case showMeeting(UUID, CGRect)
    case showReference(UUID, CGRect)
    case page(index: Int, count: Int)
    case update(String, recovery: String?)
    case error(String)
    case height(Double)
    case focus(Bool)
    case link(URL)

    package init?(_ raw: Any) {
        guard let body = raw as? [String: Any], let type = body["type"] as? String else { return nil }
        if ["ready", "presented", "requestPage", "viewport"].contains(type) {
            guard let event = Self.projection(type, body: body) else { return nil }
            self = event
        } else if ["copy", "openThread", "stopThread", "decide", "showMeeting", "showReference"].contains(type) {
            guard let event = Self.chat(type, body: body) else { return nil }
            self = event
        } else {
            guard let event = Self.document(type, body: body) else { return nil }
            self = event
        }
    }

    private static func projection(_ type: String, body: [String: Any]) -> Self? {
        switch type {
        case "ready": return .ready
        case "presented":
            guard let sequence = body["seq"] as? Int else { return nil }
            return .presented(sequence)
        case "requestPage":
            guard let direction = body["direction"] as? String, ["earlier", "later"].contains(direction) else { return nil }
            return .requestPage(earlier: direction == "earlier")
        case "viewport":
            guard let sequence = body["seq"] as? Int, let following = body["following"] as? Bool else { return nil }
            let offset = body["offset"] as? Double ?? 0
            guard offset.isFinite else { return nil }
            return .viewport(sequence: sequence, following: following, anchorID: body["anchorID"] as? String, offset: offset)
        default: return nil
        }
    }

    private static func chat(_ type: String, body: [String: Any]) -> Self? {
        switch type {
        case "copy", "openThread", "stopThread":
            guard let value = body[type == "copy" ? "text" : "id"] as? String, !value.isEmpty else { return nil }
            return type == "copy" ? .copy(value) : type == "openThread" ? .openThread(value) : .stopThread(value)
        case "decide":
            guard let thread = body["thread"] as? String, let request = body["request"] as? String,
                  let action = body["action"] as? Int else { return nil }
            return .decide(thread: thread, request: request, action: action)
        case "showMeeting", "showReference":
            guard let id = (body["id"] as? String).flatMap(UUID.init(uuidString:)), let fields = body["rect"] as? [String: Double] else { return nil }
            let coordinates = [fields["x"] ?? 0, fields["y"] ?? 0, fields["width"] ?? 0, fields["height"] ?? 0]
            guard coordinates.allSatisfy(\.isFinite), coordinates[2] >= 0, coordinates[3] >= 0 else { return nil }
            let rect = CGRect(x: coordinates[0], y: coordinates[1], width: coordinates[2], height: coordinates[3])
            return type == "showMeeting" ? .showMeeting(id, rect) : .showReference(id, rect)
        default: return nil
        }
    }

    private static func document(_ type: String, body: [String: Any]) -> Self? {
        switch type {
        case "page":
            guard let index = body["index"] as? Int, let count = body["count"] as? Int, index >= 0, count >= 0 else { return nil }
            return .page(index: index, count: count)
        case "update":
            guard let update = body["update"] as? String else { return nil }
            return .update(update, recovery: body["recovery"] as? String)
        case "error":
            guard let message = body["message"] as? String else { return nil }
            return .error(message)
        case "height":
            guard let text = body["height"] as? String, let height = Double(text), height.isFinite, height > 0 else { return nil }
            return .height(height)
        case "focus":
            guard let focused = body["focused"] as? String, ["true", "false"].contains(focused) else { return nil }
            return .focus(focused == "true")
        case "link":
            guard let text = body["url"] as? String, let url = URL(string: text),
                  ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return .link(url)
        default: return nil
        }
    }
}
