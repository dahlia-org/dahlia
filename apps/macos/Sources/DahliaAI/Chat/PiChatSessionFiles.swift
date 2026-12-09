import DahliaDomain
import DahliaFoundation
import Foundation

/// Locates Pi runtime resume files and decodes message blocks shared with stored chat history.
package enum PiChatSessionFiles {
    package static func file(id: String, in directory: URL) throws -> URL? {
        guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { return nil }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        return files.first { $0.lastPathComponent.hasSuffix("_\(id).jsonl") }
    }

    /// Recovers an interrupted reset left by releases that reused the thread ID as the Pi session ID.
    package static func recoverReset(id: String, in directories: [URL], committedSequence: Int64) throws {
        let folders = try directories.filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        let files = try folders.flatMap { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
        let pendingPrefix = "_\(id).jsonl.clearing."
        for pending in files where pending.lastPathComponent.contains(pendingPrefix) {
            guard let previousSequence = Int64(pending.pathExtension) else { continue }
            let original = pending.deletingPathExtension().deletingPathExtension()
            if committedSequence > previousSequence {
                try FileManager.default.moveItem(at: pending, to: original.appendingPathExtension("\(previousSequence).cleared"))
            } else {
                // Pi may have created a provisional file during startup. Keep it out of resume lookup too.
                for file in files where file.lastPathComponent.hasSuffix("_\(id).jsonl") {
                    try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("cleared-\(UUID.v7().uuidString)"))
                }
                try FileManager.default.moveItem(at: pending, to: original)
            }
        }
    }

    /// Rewrites the header's `cwd`, the folder Pi runs the session in, when it names another folder.
    package static func setWorkingDirectory(_ directory: URL, in url: URL) throws {
        let data = try Data(contentsOf: url)
        let headerEnd = data.firstIndex(of: UInt8(ascii: "\n")) ?? data.endIndex
        guard var header = try JSONDecoder().decode(JSONValue.self, from: data[..<headerEnd]).objectValue else {
            throw PiRuntimeError.invalidProtocolResponse
        }
        guard header["cwd"]?.stringValue != directory.path else { return }
        header["cwd"] = .string(directory.path)
        try (JSONEncoder().encode(JSONValue.object(header)) + data[headerEnd...]).write(to: url, options: .atomic)
    }

    package static func messages(_ records: [[String: JSONValue]]) -> [ChatMessage] {
        var messages: [ChatMessage] = []
        var assistant: ChatMessage?
        func flush() {
            if let assistant, !assistant.text.isEmpty || !assistant.reasoning.isEmpty { messages.append(assistant) }
            assistant = nil
        }
        for record in records where record["type"]?.stringValue == "message" {
            guard let id = record["id"]?.stringValue, let message = record["message"]?.objectValue else { continue }
            let blocks = contentBlocks(message["content"])
            switch message["role"]?.stringValue {
            case "user":
                flush()
                let decoded = ChatPromptCodec.decodeTextBlocks([text(blocks, type: "text", key: "text")])
                let images = Array(blocks.compactMap { block -> ChatImageAttachment? in
                    guard block["type"]?.stringValue == "image",
                          let data = block["data"]?.stringValue,
                          let mimeType = block["mimeType"]?.stringValue else { return nil }
                    return ChatImageAttachment(dataURI: "data:\(mimeType);base64,\(data)")
                }.prefix(ChatImageAttachment.maximumAttachmentCount))
                guard decoded.text.nilIfBlank != nil || !images.isEmpty else { continue }
                messages.append(ChatMessage(id: id, role: .user, text: decoded.text, context: decoded.context, images: images))
            case "assistant":
                var current = assistant ?? ChatMessage(id: id, role: .assistant, text: "")
                current.text = [current.text, text(blocks, type: "text", key: "text")].filter { !$0.isEmpty }.joined(separator: "\n\n")
                current.reasoning = [current.reasoning, text(blocks, type: "thinking", key: "thinking")]
                    .filter { !$0.isEmpty }.joined(separator: "\n\n")
                assistant = current
            default:
                continue
            }
        }
        flush()
        return messages
    }

    package static func text(_ blocks: [[String: JSONValue]], type: String, key: String) -> String {
        ChatInputCodec.text(blocks, type: type, key: key)
    }

    private static func contentBlocks(_ content: JSONValue?) -> [[String: JSONValue]] {
        if let text = content?.stringValue { return [["type": .string("text"), "text": .string(text)]] }
        return content?.arrayValue?.compactMap(\.objectValue) ?? []
    }
}
