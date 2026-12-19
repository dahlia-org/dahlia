import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class AgentLearningSettingsModel {
    package var changes: [AgentLearningChangeRecord] = []
    package var changePreviews: [UUID: (before: String?, after: String?)] = [:]
    package var error: String?
    package var isBusy = false
    private let service: ChatSessionEngine

    package init(service: ChatSessionEngine) {
        self.service = service
    }

    package func refresh() async {
        do {
            let memory = try await self.service.memoryService()
            let key = AppAccount.key
            let loaded = try await Self.readChanges(memory, account: key)
            changes = loaded.0
            changePreviews = loaded.1
        } catch { self.error = error.localizedDescription }
    }

    package nonisolated static func preview(_ value: String, kind: String) -> String {
        let text: String
        var truncated = false
        if kind == "skill", let snapshot = try? JSONDecoder().decode(AgentSkillSnapshot.self, from: Data(value.utf8)) {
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
    private nonisolated static func readChanges(_ memory: AgentMemoryService, account key: String) async throws
        -> ([AgentLearningChangeRecord], [UUID: (before: String?, after: String?)]) {
        let changes = try memory.changes(account: key)
        let previews = Dictionary(uniqueKeysWithValues: changes.map { change in
            (change.id, (
                before: change.before.map { Self.preview($0, kind: change.kind) },
                after: change.after.map { Self.preview($0, kind: change.kind) }
            ))
        })
        return (changes, previews)
    }
}
