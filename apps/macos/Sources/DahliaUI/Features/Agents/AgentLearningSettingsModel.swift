import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class AgentLearningSettingsModel {
    package var memories: [AgentMemoryRecord] = []
    package var changes: [AgentLearningChangeRecord] = []
    package var changePreviews: [UUID: (before: String?, after: String?)] = [:]
    package var error: String?
    package var isBusy = false
    /// The agent whose own notes this shows, in its panel; nil for Settings, the memory every chat shares.
    package let agentID: String?

    private let service: ChatSessionEngine

    package init(agentID: String? = nil, service: ChatSessionEngine) {
        self.service = service
        self.agentID = agentID
    }

    /// The tool target an entry of this model is changed through.
    package func store(_ target: String) -> String {
        agentID == nil ? target : "agent"
    }

    package func refresh() async {
        do {
            let memory = try await self.service.memoryService()
            let key = AppAccount.key
            let agentID = agentID
            let loaded = try await Self.readMemory(memory, account: key, agentID: agentID)
            memories = loaded.0
            changes = loaded.1
            changePreviews = loaded.2
        } catch { self.error = error.localizedDescription }
    }

    package nonisolated static func preview(_ value: String, kind: String) -> String {
        let text: String
        var truncated = false
        if kind == "memory", let entry = try? JSONDecoder().decode(AgentMemoryRecord.self, from: Data(value.utf8)) {
            text = entry.content
        } else if kind == "skill", let snapshot = try? JSONDecoder().decode(AgentSkillSnapshot.self, from: Data(value.utf8)) {
            let files = snapshot.files.mapValues { data in
                String(data: data, encoding: .utf8) ?? "(\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))"
            }
            truncated = files.reduce(max(0, files.count - 1) * 2) { $0 + $1.key.count + 1 + $1.value.count } > 12000
            var parts: [String] = []
            var remaining = 12001
            for path in files.keys.sorted() where remaining > 0 {
                let part = String((path + "\n" + (files[path] ?? "")).prefix(remaining))
                parts.append(part)
                remaining -= part.count + 2
            }
            text = parts.joined(separator: "\n\n")
        } else {
            text = value
        }
        return truncated || text.count > 12000 ? String(text.prefix(12000)) + "\n…\n" + L10n.agentLearningPreviewLimit : text
    }

    package func saveMemory(target: String, content: String, replacing entry: AgentMemoryRecord?) async {
        await perform {
            let operation: JSONValue = entry
                .map { .object(["action": .string("patch"), "old_text": .string($0.content), "content": .string(content)]) } ?? .object([
                    "action": .string("add"),
                    "content": .string(content),
                ])
            let service = try await self.service.memoryService()
            let key = AppAccount.key
            let agentID = agentID
            let store = store(target)
            let result = try await Self.applyMemory(service, account: key, agentID: agentID, store: store, operation: operation, entry: entry)
            if result
                .objectValue?["success"] ==
                .bool(false) { throw AgentLearningText.failure(result.objectValue?["error"]?.stringValue ?? "Memory update failed.") }
        }
    }

    package func remove(_ entries: [AgentMemoryRecord]) async {
        await perform {
            let service = try await self.service.memoryService()
            let key = AppAccount.key
            let agentID = agentID
            let stores = ["user", "memory"].map { (target: $0, store: store($0)) }
            try await Self.removeMemories(service, account: key, agentID: agentID, stores: stores, entries: entries)
        }
    }

    package func resolve(_ change: AgentLearningChangeRecord, action: String) async {
        await perform {
            if change.kind == "skill" {
                let service = try await self.service.skillService()
                let root = try await self.service.skillsRoot()
                if action == "undo" {
                    try await service.undo(id: change.id, account: AppAccount.key, root: root)
                } else {
                    try await service.resolveProposal(id: change.id, account: AppAccount.key, root: root, approve: action == "approve")
                }
            } else {
                let service = try await self.service.memoryService()
                let account = AppAccount.key
                try await Self.resolveMemory(service, changeID: change.id, account: account, action: action)
            }
        }
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await operation()
            await refresh()
        } catch { self.error = error.localizedDescription }
    }

    @concurrent
    private nonisolated static func readMemory(_ memory: AgentMemoryService, account key: String, agentID: String?) async throws
        -> ([AgentMemoryRecord], [AgentLearningChangeRecord], [UUID: (before: String?, after: String?)]) {
        let changes = try memory.changes(account: key, agent: agentID)
        let previews = Dictionary(uniqueKeysWithValues: changes.map { change in
            (change.id, (
                before: change.before.map { Self.preview($0, kind: change.kind) },
                after: change.after.map { Self.preview($0, kind: change.kind) }
            ))
        })
        return try (memory.entries(account: key, agent: agentID), changes, previews)

    }

    @concurrent
    private nonisolated static func applyMemory(
        _ service: AgentMemoryService,
        account key: String,
        agentID: String?,
        store: String,
        operation: JSONValue,
        entry: AgentMemoryRecord?
    ) async throws -> JSONValue {
        try service.execute(
            .object(["target": .string(store), "operations": .array([operation])]),
            account: key,
            thread: nil,
            createdBy: "user",
            agent: agentID,
            selected: entry.map { [$0] } ?? []
        )

    }

    @concurrent
    private nonisolated static func removeMemories(
        _ service: AgentMemoryService,
        account key: String,
        agentID: String?,
        stores: [(target: String, store: String)],
        entries: [AgentMemoryRecord]
    ) async throws {
        for (target, store) in stores {
            let selected = entries.filter { $0.target == target }
            let operations = selected.map { JSONValue.object([
                "action": .string("remove"),
                "old_text": .string($0.content),
            ])
            }
            guard !operations.isEmpty else { continue }
            let result = try service.execute(
                .object(["target": .string(store), "operations": .array(operations)]),
                account: key,
                thread: nil,
                createdBy: "user",
                agent: agentID,
                selected: selected
            )
            if result
                .objectValue?["success"] ==
                .bool(false) { throw AgentLearningText.failure(result.objectValue?["error"]?.stringValue ?? "Memory update failed.") }
        }

    }

    @concurrent
    private nonisolated static func resolveMemory(_ service: AgentMemoryService, changeID: UUID, account: String, action: String) async throws {
        try service.resolve(id: changeID, account: account, action: action)

    }

}
