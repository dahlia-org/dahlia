import DahliaRuntimeSupport
import Foundation

/// The memory-compatible envelope stays independent of Pi's resume-file format.
enum ChatHistoryCodec {
    /// Running work keeps its exact input until it settles, independently of Pi's session-file acknowledgement.
    static func encodeInputs(_ inputs: [AgentInput]) throws -> String {
        try String(decoding: JSONEncoder().encode(inputs), as: UTF8.self)
    }

    static func decodeInputs(_ input: String) throws -> [AgentInput] {
        try JSONDecoder().decode([AgentInput].self, from: Data(input.utf8))
    }

    static func message(_ message: [String: JSONValue], isSteer: Bool = false) -> JSONValue {
        let blocks = message["content"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let text = message["content"]?.stringValue ?? PiChatSessionFiles.text(blocks, type: "text", key: "text")
        var record: [String: JSONValue] = [
            "type": .string("message"), "role": message["role"] ?? .string("assistant"),
            "content": .string(text),
            "reasoning": .string(PiChatSessionFiles.text(blocks, type: "thinking", key: "thinking")),
            "images": .array(blocks.filter { $0["type"]?.stringValue == "image" }.map(JSONValue.object)),
        ]
        if isSteer { record["deliveryMode"] = .string("steer") }
        return .object(record)
    }

    /// `startsFreshSession` marks the message `/clear` sent; Pi's session holds nothing before it.
    static func user(
        _ inputs: [AgentInput], isSteer: Bool = false, startsFreshSession: Bool = false, piSessionID: String? = nil
    ) -> JSONValue {
        let prompt = PiRuntimeService.prompt(PiChatService.textJoined(inputs))
        var blocks: [JSONValue] = [.object(["type": .string("text"), "text": prompt["message"] ?? .string("")])]
        blocks += prompt["images"]?.arrayValue ?? []
        let item = message(["role": .string("user"), "content": .array(blocks)], isSteer: isSteer)
        guard startsFreshSession, var record = item.objectValue else { return item }
        record["freshSession"] = .bool(true)
        if let piSessionID { record["piSessionID"] = .string(piSessionID) }
        return .object(record)
    }

    static func messages(_ items: [ChatItemRecord]) throws -> [ChatMessage] {
        try messages(items.map(ChatItem.init))
    }

    static func messages(_ items: [ChatItem]) -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var records: [[String: JSONValue]] = []
        var steeredIDs: Set<String> = []
        var freshSessionIDs: Set<String> = []
        var runIDs: [String: UUID] = [:]
        let timestamps = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.createdAt) })
        /// A notification starts a run without a user message, so it also ends the reply before it.
        func flush() {
            messages += PiChatSessionFiles.messages(records).map { message in
                var restored = message
                restored.isSteer = message.role == .user && steeredIDs.contains(message.id)
                restored.startsFreshSession = message.role == .user && freshSessionIDs.contains(message.id)
                restored.runID = runIDs[message.id]
                restored.timestamp = timestamps[message.id]
                return restored
            }
            records = []
        }
        for item in items {
            guard let data = item.data.objectValue else { continue }
            switch data["type"]?.stringValue {
            case "tool_call", "tool_result":
                flush()
                let status: ChatToolActivity.Status = switch data["status"]?.stringValue {
                case "failed": .failed
                case "inaccessible": .inaccessible
                default: data["type"]?.stringValue == "tool_result" ? .succeeded : .running
                }
                let activity = ChatToolActivity(
                    name: String((data["name"]?.stringValue ?? "tool").prefix(128)), status: status,
                    callID: data["callID"]?.stringValue,
                    detail: ChatToolActivity.displayDetail(data["arguments"]),
                    input: ChatToolActivity.displayInput(data["arguments"]),
                    output: ChatToolActivity.displayOutput(data["result"])
                )
                if let index = messages.indices.last, messages[index].role == .assistant, messages[index].runID == item.runID {
                    messages[index].recordToolActivity(activity)
                } else {
                    messages.append(ChatMessage(
                        id: item.id, role: .assistant, text: "", toolActivities: [activity], runID: item.runID, timestamp: item.createdAt
                    ))
                }
            case "thread_notification":
                flush()
                if let compaction = data["compaction"]?.objectValue {
                    guard let before = compaction["tokensBefore"]?.intValue, let after = compaction["tokensAfter"]?.intValue else { continue }
                    messages.append(ChatMessage(
                        id: item.id, role: .compaction(ChatCompaction(tokensBefore: before, tokensAfter: after)), text: "",
                        runID: item.runID, timestamp: item.createdAt
                    ))
                    continue
                }
                let content = data["content"]?.stringValue ?? ""
                let notification = notification(content, notifiedAt: item.createdAt)
                messages.append(ChatMessage(
                    id: item.id, role: .notice(.info), text: notification.text, threadResults: notification.results, runID: item.runID,
                    // Opens its run: the collapsed steps measure from here.
                    timestamp: item.createdAt
                ))
            case "message":
                // Canonical items retain their response boundaries, IDs, and completion timestamps.
                flush()
                runIDs[item.id] = item.runID
                if data["deliveryMode"]?.stringValue == "steer" { steeredIDs.insert(item.id) }
                if data["freshSession"]?.boolValue == true { freshSessionIDs.insert(item.id) }
                var blocks: [JSONValue] = [.object(["type": .string("text"), "text": data["content"] ?? .string("")])]
                blocks.append(.object(["type": .string("thinking"), "thinking": data["reasoning"] ?? .string("")]))
                blocks += data["images"]?.arrayValue ?? []
                records.append([
                    "type": .string("message"),
                    "id": .string(item.id),
                    "message": .object(["role": data["role"] ?? .null, "content": .array(blocks)]),
                ])
            default:
                continue
            }
        }
        flush()
        return messages
    }

    private static func notification(_ content: String, notifiedAt: Date) -> (text: String, results: [ChatThreadResult]) {
        guard let start = content.firstIndex(of: "\n"), let end = content.range(of: "</thread_results>")?.lowerBound,
              start < end,
              let rows = try? JSONDecoder().decode(JSONValue.self, from: Data(content[start ..< end].utf8)).arrayValue else { return (content, []) }
        var text: [String] = []
        var results: [ChatThreadResult] = []
        for row in rows {
            guard let fields = row.objectValue, let title = fields["title"]?.stringValue,
                  let status = fields["status"]?.stringValue else { continue }
            text.append([title + " · " + L10n.chatRunStatus(status), fields["excerpt"]?.stringValue ?? ""]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
            guard let threadID = fields["thread_id"]?.stringValue,
                  let runID = fields["run_id"]?.stringValue else { continue }
            let completedAt: Date? = if case let .number(seconds)? = fields["completed_at"] {
                Date(timeIntervalSince1970: seconds)
            } else {
                nil
            }
            let startedAt: Date? = if case let .number(seconds)? = fields["started_at"] {
                Date(timeIntervalSince1970: seconds)
            } else {
                nil
            }
            results.append(ChatThreadResult(id: runID, thread: ChatThreadSummary(
                id: threadID, title: title, updatedAt: completedAt ?? notifiedAt, status: status,
                firstMessage: fields["excerpt"]?.stringValue, model: fields["model"]?.stringValue,
                startedAt: startedAt, completedAt: completedAt
            )))
        }
        return (text.joined(separator: "\n\n"), results)
    }

    /// Bound tool payloads independently; keep valid JSON and an explicit truncation marker.
    static func bounded(_ value: JSONValue) throws -> JSONValue {
        let bytes = try JSONEncoder().encode(value)
        guard bytes.count > 65536 else { return value }
        return .object(["truncated": .bool(true), "preview": .string(String(decoding: bytes.prefix(65536), as: UTF8.self))])
    }

    static func assistantItems(_ message: [String: JSONValue]) throws -> [JSONValue] {
        var items = [Self.message(message)]
        for block in message["content"]?.arrayValue?.compactMap(\.objectValue) ?? [] where block["type"]?.stringValue == "toolCall" {
            try items.append(.object([
                "type": .string("tool_call"), "callID": block["id"] ?? .null,
                "name": block["name"] ?? .null, "arguments": bounded(block["arguments"] ?? .null),
            ]))
        }
        return items
    }

    static func toolResult(_ message: [String: JSONValue]) throws -> JSONValue {
        let activity = PiChatService.toolActivity([
            "type": .string("tool_execution_end"), "toolName": message["toolName"] ?? .string("tool"),
            "isError": message["isError"] ?? .bool(false), "result": .object(["content": message["content"] ?? .null]),
        ])
        let status = activity?.status == .inaccessible ? "inaccessible" : message["isError"]?.boolValue == true ? "failed" : "succeeded"
        return try .object([
            "type": .string("tool_result"), "callID": message["toolCallId"] ?? .null,
            "name": message["toolName"] ?? .null,
            "status": .string(status),
            "result": bounded(message["content"] ?? .null),
        ])
    }
}
