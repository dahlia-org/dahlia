import DahliaRuntimeSupport
import Foundation

/// Locates Pi runtime resume files and decodes message blocks shared with stored chat history.
enum PiChatSessionFiles {
    static func file(id: String, in directory: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.lastPathComponent.hasSuffix("_\(id).jsonl") }
    }

    /// A pending filename records the previous durable reset sequence, so a crash needs no in-memory rollback state.
    static func recoverReset(id: String, in directories: [URL], committedSequence: Int64) throws {
        let folders = try directories.filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        let files = try folders.flatMap { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
        let pendingPrefix = "_\(id).jsonl.clearing."
        for pending in files where pending.lastPathComponent.contains(pendingPrefix) {
            guard let previousSequence = Int64(pending.pathExtension) else { continue }
            let original = pending.deletingPathExtension().deletingPathExtension()
            // The pending stub is the reset marker; a crash may have left its archive at the original path.
            try moveArchive(of: original, to: pending)
            if committedSequence > previousSequence {
                let retired = original.appendingPathExtension("\(previousSequence).cleared")
                try moveArchive(of: pending, to: retired)
                try FileManager.default.moveItem(at: pending, to: retired)
            } else {
                // Pi may have created a provisional file during startup. Keep it out of resume lookup too.
                for file in files where file.lastPathComponent.hasSuffix("_\(id).jsonl") {
                    let retired = file.appendingPathExtension("cleared-\(UUID.v7().uuidString)")
                    try moveArchive(of: file, to: retired)
                    try FileManager.default.moveItem(at: file, to: retired)
                }
                try moveArchive(of: pending, to: original)
                try FileManager.default.moveItem(at: pending, to: original)
            }
        }
    }

    /// pi-session-slim's archive of a session (`<file>.zst`) follows the file, so `/session-slim restore` cannot bring back
    /// a retired session. Pending and retired archives are outside Pi's `.jsonl.zst` lookup.
    static func moveArchive(of file: URL, to destination: URL) throws {
        let archive = URL(fileURLWithPath: file.path + ".zst")
        guard FileManager.default.fileExists(atPath: archive.path) else { return }
        try FileManager.default.moveItem(at: archive, to: URL(fileURLWithPath: destination.path + ".zst"))
    }

    /// Rewrites the header's `cwd`, the folder Pi runs the session in, when it names another folder.
    static func setWorkingDirectory(_ directory: URL, in url: URL) throws {
        let data = try Data(contentsOf: url)
        let headerEnd = data.firstIndex(of: UInt8(ascii: "\n")) ?? data.endIndex
        guard var header = try? JSONDecoder().decode(JSONValue.self, from: data[..<headerEnd]).objectValue,
              header["cwd"]?.stringValue != directory.path else { return }
        header["cwd"] = .string(directory.path)
        try (JSONEncoder().encode(JSONValue.object(header)) + data[headerEnd...]).write(to: url, options: .atomic)
    }

    static func messages(_ records: [[String: JSONValue]]) -> [ChatMessage] {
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

    static func text(_ blocks: [[String: JSONValue]], type: String, key: String) -> String {
        blocks.filter { $0["type"]?.stringValue == type }.compactMap { $0[key]?.stringValue }.joined()
    }

    private static func contentBlocks(_ content: JSONValue?) -> [[String: JSONValue]] {
        if let text = content?.stringValue { return [["type": .string("text"), "text": .string(text)]] }
        return content?.arrayValue?.compactMap(\.objectValue) ?? []
    }
}
