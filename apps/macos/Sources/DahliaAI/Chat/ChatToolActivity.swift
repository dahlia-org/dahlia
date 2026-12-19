import DahliaDomain
import DahliaFoundation
import Foundation

/// Bounded display metadata; complete arguments and output remain in the item log.
package struct ChatToolActivity: Equatable, Sendable {
    package enum Status: Equatable, Sendable {
        case running, succeeded, failed, inaccessible
    }

    package let name: String
    package let status: Status
    package var callID: String?
    package var detail: String?
    package var input: String?
    package var output: String?

    package var toolSymbol: String {
        switch name.lowercased() {
        case "read": "eye"
        case "bash", "shell", "exec": "terminal"
        case "edit", "write", "apply_patch": "pencil.line"
        case "grep", "find", "ls", "search", "web_search": "magnifyingglass"
        default: "hammer"
        }
    }

    package static func displayDetail(_ arguments: JSONValue?) -> String? {
        let fields = arguments?.objectValue ?? [:]
        return ["path", "file_path", "command", "cmd", "query", "pattern"].lazy
            .compactMap { fields[$0]?.stringValue?.nilIfBlank }.first.map { String($0.prefix(240)) }
    }

    /// A call's later event replaces its status and keeps what only the earlier one carried.
    package func merging(_ earlier: Self) -> Self {
        var merged = self
        merged.detail = detail ?? earlier.detail
        merged.input = input ?? earlier.input
        merged.output = output ?? earlier.output
        return merged
    }

    /// The command for shells, otherwise the arguments as JSON.
    package static func displayInput(_ arguments: JSONValue?) -> String? {
        guard let arguments, arguments != .null else { return nil }
        if let command = arguments.objectValue.flatMap({ $0["command"] ?? $0["cmd"] })?.stringValue {
            return bounded(command, limit: inputLimit)
        }
        return json(arguments).map { bounded($0, limit: inputLimit) }
    }

    /// Text blocks of a tool result, or a saved preview when the stored result was truncated.
    package static func displayOutput(_ content: JSONValue?) -> String? {
        guard let content, content != .null else { return nil }
        if let preview = content.objectValue?["preview"]?.stringValue { return bounded(preview, limit: outputLimit) }
        let texts = content.arrayValue?.compactMap { $0.objectValue?["text"]?.stringValue } ?? []
        let text = texts.isEmpty ? content.stringValue ?? json(content) : texts.joined(separator: "\n")
        return text?.nilIfBlank.map { bounded($0, limit: outputLimit) }
    }

    // Bound the display copy without changing the stored payload.
    private static let inputLimit = 4096
    private static let outputLimit = 16384

    private static func bounded(_ text: String, limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) + "\n…" : text
    }

    private static func json(_ value: JSONValue) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    package var text: String {
        switch status {
        case .running: L10n.chatToolRunning(name)
        case .succeeded: L10n.chatToolSucceeded(name)
        case .failed: L10n.chatToolFailed(name)
        case .inaccessible: L10n.chatToolInaccessible(name)
        }
    }

    package var symbol: String {
        switch status {
        case .running: "gearshape"
        case .succeeded: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .inaccessible: "lock.circle"
        }
    }

    package init(name: String, status: Status, callID: String? = nil, detail: String? = nil, input: String? = nil, output: String? = nil) {
        self.name = name
        self.status = status
        self.callID = callID
        self.detail = detail
        self.input = input
        self.output = output
    }

    package static func fromEvent(_ event: [String: JSONValue]) -> Self? {
        guard let name = event["toolName"]?.stringValue else { return nil }
        let status: Self.Status
        switch event["type"]?.stringValue {
        case "tool_execution_start":
            status = .running
        case "tool_execution_end":
            if event["isError"]?.boolValue == true {
                let content = event["result"]?.objectValue?["content"]?.arrayValue ?? []
                let inaccessible = content.prefix(16).contains { block in
                    guard let text = block.objectValue?["text"]?.stringValue else { return false }
                    let message = text.prefix(4096).lowercased()
                    return message.contains("operation not permitted") || message.contains("permission denied")
                        || message.contains("cannot read ") || message.contains("eacces") || message.contains("eperm")
                }
                status = inaccessible ? .inaccessible : .failed
            } else {
                status = .succeeded
            }
        default:
            return nil
        }
        return Self(
            name: String(name.prefix(128)), status: status,
            callID: event["toolCallId"]?.stringValue,
            detail: Self.displayDetail(name == "memory" ? nil : event["args"]),
            input: Self.displayInput(name == "memory" ? nil : event["args"]),
            output: name == "memory" ? nil : Self.displayOutput(event["result"]?.objectValue?["content"] ?? event["result"])
        )
    }

}
