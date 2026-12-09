import DahliaDomain
import DahliaFoundation
import Foundation

package enum ChatInputCodec {
    /// Running work keeps its exact input until it settles, independently of Pi's session-file acknowledgement.
    package static func encodeInputs(_ inputs: [AgentInput]) throws -> String {
        try String(decoding: JSONEncoder().encode(inputs), as: UTF8.self)
    }

    package static func decodeInputs(_ input: String) throws -> [AgentInput] {
        try JSONDecoder().decode([AgentInput].self, from: Data(input.utf8))
    }

    package static func message(_ message: [String: JSONValue], isSteer: Bool = false) -> JSONValue {
        let blocks = message["content"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let text = message["content"]?.stringValue ?? text(blocks, type: "text", key: "text")
        var record: [String: JSONValue] = [
            "type": .string("message"), "role": message["role"] ?? .string("assistant"),
            "content": .string(text),
            "reasoning": .string(Self.text(blocks, type: "thinking", key: "thinking")),
            "images": .array(blocks.filter { $0["type"]?.stringValue == "image" }.map(JSONValue.object)),
        ]
        if isSteer { record["deliveryMode"] = .string("steer") }
        return .object(record)
    }

    /// `startsFreshSession` marks the message `/clear` sent; Pi's session holds nothing before it.
    package static func user(
        _ inputs: [AgentInput], isSteer: Bool = false, startsFreshSession: Bool = false, piSessionID: String? = nil
    ) -> JSONValue {
        let prompt = AgentInputCodec.prompt(AgentInputCodec.textJoined(inputs))
        var blocks: [JSONValue] = [.object(["type": .string("text"), "text": prompt["message"] ?? .string("")])]
        blocks += prompt["images"]?.arrayValue ?? []
        let item = message(["role": .string("user"), "content": .array(blocks)], isSteer: isSteer)
        guard startsFreshSession, var record = item.objectValue else { return item }
        record["freshSession"] = .bool(true)
        if let piSessionID { record["piSessionID"] = .string(piSessionID) }
        return .object(record)
    }

    package static func text(_ blocks: [[String: JSONValue]], type: String, key: String) -> String {
        blocks.filter { $0["type"]?.stringValue == type }.compactMap { $0[key]?.stringValue }.joined()
    }
}
