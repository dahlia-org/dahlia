import DahliaDomain
import DahliaFoundation
import Foundation

enum AgentNotes {
    static let limit = 8000
    static let template = """
    # MEMORY.md

    <!-- Your curated long-term memory: durable facts, preferences, and commitments. Keep it tight. -->

    ## Facts

    ## Preferences

    ## Commitments
    """

    static func create(home: URL, legacy: [String]) throws {
        let notes = legacy.map { "- " + $0.split(whereSeparator: \.isNewline).joined(separator: " ") }.joined(separator: "\n")
        let text = notes.isEmpty ? template : template.replacingOccurrences(of: "## Facts", with: "## Facts\n\n" + notes)
        try validate(text)
        try Data(text.utf8).write(to: home.appending(path: "MEMORY.md"), options: .withoutOverwriting)
    }

    static func read(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              (attributes[.referenceCount] as? NSNumber)?.intValue == 1,
              (attributes[.size] as? NSNumber)?.intValue ?? 0 <= 65536 else { throw CocoaError(.fileReadNoPermission) }
        return try String(contentsOf: url, encoding: .utf8)
    }

    static func validate(_ text: String) throws {
        guard text.unicodeScalars.count <= limit, text.hasPrefix("# MEMORY.md\n"),
              text.components(separatedBy: "\n").filter({ $0.hasPrefix("## ") }) == ["## Facts", "## Preferences", "## Commitments"]
        else { throw AgentLearningText.failure(L10n.agentNotesInvalid) }
    }

    struct Changes: Decodable {
        struct Edit: Decodable {
            let section: String
            let before: String
            let after: String
        }

        let edits: [Edit]

        func applying(to original: String) throws -> String {
            try AgentNotes.validate(original)
            var lines = original.components(separatedBy: "\n")
            for edit in edits {
                guard ["Facts", "Preferences", "Commitments"].contains(edit.section),
                      let heading = lines.firstIndex(of: "## " + edit.section),
                      !edit.before.contains(where: \.isNewline), !edit.after.contains(where: \.isNewline),
                      edit.after.isEmpty || edit.after.nilIfBlank != nil,
                      !edit.before.isEmpty || !edit.after.isEmpty else { throw AgentLearningText.failure(L10n.agentNotesInvalid) }
                let start = heading + 1
                let end = lines[start...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
                let range = start ..< end
                let replacement = "- " + edit.after
                if edit.before.isEmpty {
                    if !lines[range].contains(replacement) { lines.insert(replacement, at: start) }
                } else {
                    let matches = range.filter { lines[$0].utf8.elementsEqual(("- " + edit.before).utf8) }
                    guard matches.count == 1, let index = matches.first else { throw AgentLearningText.failure(L10n.agentNotesConflict) }
                    if edit.after.isEmpty { lines.remove(at: index) } else { lines[index] = replacement }
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    static func save(_ text: String, expected: String, url: URL) throws {
        try validate(text)
        guard try read(url).utf8.elementsEqual(expected.utf8) else { throw AgentLearningText.failure(L10n.agentNotesConflict) }
        guard !text.utf8.elementsEqual(expected.utf8) else { return }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

package extension ChatSessionEngine {
    func loadAgentMemory(_ id: String) throws -> String {
        let notes = try agentMemoryForEditing(id)
        if let error = notes.error { throw AgentLearningText.failure(error) }
        return notes.text
    }

    func agentMemoryForEditing(_ id: String) throws -> (text: String, error: String?) {
        let home = try botHome(agent(id))
        let url = home.appending(path: "MEMORY.md")
        let migrated = PreferenceKey<Bool>("agentNotesImported." + id)
        if !FileManager.default.fileExists(atPath: url.path) {
            let legacy = try preferences.bool(for: migrated) ? [] : memoryService().entries(account: AppAccount.key, agent: id).map(\.content)
            try AgentNotes.create(home: home, legacy: legacy)
        }
        let text = try AgentNotes.read(url)
        do {
            try AgentNotes.validate(text)
            try adapters.validateLearningContent(text)
        } catch { return (text, error.localizedDescription) }
        if !preferences.bool(for: migrated) { preferences.set(true, for: migrated) }
        return (text, nil)
    }

    func agentMemoryURL(_ id: String) throws -> URL {
        try agentLocator.agentHomeURL(agent(id).directory).appending(path: "MEMORY.md")
    }

    func saveAgentMemory(_ id: String, expected: String, text: String, manual: Bool = false) throws {
        if !manual {
            try AgentNotes.validate(expected)
            try adapters.validateLearningContent(expected)
        }
        try adapters.validateLearningContent(text)
        try AgentNotes.save(text, expected: expected, url: agentMemoryURL(id))
    }
}
