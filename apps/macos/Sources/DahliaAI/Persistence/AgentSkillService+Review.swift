import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentSkillService {
    internal static func apply(_ op: [String: JSONValue], action: String, path: String, files: inout [String: Data]) throws {
        switch action {
        case "create":
            guard files.isEmpty,
                  let content = op["content"]?.stringValue
            else { throw AgentLearningText.failure("Skill already exists or create content missing.") }
            files["SKILL.md"] = Data(content.utf8)
        case "patch":
            if let content = op["content"]?.stringValue {
                guard path == "SKILL.md" else { throw AgentLearningText.failure("Full rewrite applies only to SKILL.md.") }
                files[path] = Data(content.utf8)
            } else {
                guard let old = op["old_string"]?.stringValue, !old.isEmpty, let new = op["new_string"]?.stringValue,
                      let data = files[path], let content = String(data: data, encoding: .utf8),
                      content.contains(old) else { throw AgentLearningText.failure("old_string must match the current file.") }
                let all = op["replace_all"] == .bool(true)
                guard all || content.components(separatedBy: old).count == 2 else { throw AgentLearningText.failure("old_string is ambiguous.") }
                files[path] = Data(content.replacingOccurrences(of: old, with: new).utf8)
            }
        case "write_file":
            guard path != "SKILL.md",
                  let text = op["file_content"]?.stringValue
            else { throw AgentLearningText.failure("Use patch for SKILL.md; write_file requires file_content.") }
            files[path] = Data(text.utf8)
        case "remove_file":
            guard path != "SKILL.md",
                  files.removeValue(forKey: path) != nil else { throw AgentLearningText.failure("Supporting file not found.") }
        case "delete": files = [:]
        default: throw AgentLearningText.failure("Use create, patch, write_file, remove_file, or delete.")
        }
    }

    func undo(id: UUID, account: String, root: URL) throws {
        try dbQueue.write { db in
            guard var change = try AgentLearningChangeRecord.fetchOne(db, key: id), change.accountID == account,
                  change.kind == "skill", change.status == "applied",
                  Self.validName(change.target) else { throw AgentLearningText.failure("Change not found.") }
            guard try !Self.locked(db, name: change.target, account: account) else { throw AgentLearningText.failure("Skill is locked.") }
            let directory = root.appending(path: change.target)
            let current = FileManager.default.fileExists(atPath: directory.path) ? try Self.package(directory) : AgentSkillSnapshot()
            let expected = try change.after.map {
                try JSONDecoder().decode(AgentSkillSnapshot.self, from: Data($0.utf8))
            } ?? AgentSkillSnapshot()
            guard current == expected else { throw AgentLearningText.failure("Skill changed since this update; undo would overwrite newer edits.") }
            let original = try change.before.map {
                try JSONDecoder().decode(AgentSkillSnapshot.self, from: Data($0.utf8))
            } ?? AgentSkillSnapshot()
            try Self.validate(original.files, name: change.target, validateContent: validateContent)
            do {
                try Self.replace(original, at: directory)
                if change.after == nil, !original.files.isEmpty {
                    try db.execute(
                        sql: "UPDATE agent_skill_states SET state='active',archivedAt=NULL WHERE accountID=? AND name=?",
                        arguments: [account, change.target]
                    )
                }
                change.status = "reverted"
                try change.update(db)
            } catch {
                try Self.replace(current, at: directory)
                throw error
            }
        }
    }

    /// Captures the unlocked account skill before optimization, including supporting files and permissions.
    func editableSnapshot(name: String, account: String, root: URL) throws -> AgentSkillSnapshot {
        let directory = root.appending(path: name)
        guard Self.validName(name), FileManager.default.fileExists(atPath: directory.appending(path: "SKILL.md").path)
        else { throw AgentLearningText.failure("Only account skills can be optimized.") }
        guard try !locked(name: name, account: account) else { throw AgentLearningText.failure("Skill is locked.") }
        return try Self.package(directory)
    }

    /// Stages an optimized SKILL.md as a pending change. Upstream sends every evolved skill to human review, never a direct commit.
    func proposeOptimization(
        name: String,
        content: String,
        before: AgentSkillSnapshot,
        account: String,
        root: URL,
        runID: String,
        authorize: @Sendable (Database) throws -> Void = { _ in }
    ) throws {
        let current = try editableSnapshot(name: name, account: account, root: root)
        guard current == before else { throw AgentLearningText.failure("Skill changed during optimization; optimize it again.") }
        var files = before.files
        files["SKILL.md"] = Data(content.utf8)
        try Self.validate(files, name: name, validateContent: validateContent)
        let after = AgentSkillSnapshot(files: files, modes: before.modes)
        try dbQueue.write { db in
            try authorize(db)
            try AgentLearningChangeRecord(
                id: .v7(), accountID: account, kind: "skill", target: name,
                before: AgentLearningText.json(before), after: AgentLearningText.json(after), status: "pending",
                source: "optimizer", threadID: nil, reviewID: runID, createdAt: .now
            ).insert(db)
        }
    }

    /// Applies or discards a pending change. It applies only while the skill is still what the proposal started from.
    func resolveProposal(id: UUID, account: String, root: URL, approve: Bool) throws {
        try dbQueue.write { db in
            guard var change = try AgentLearningChangeRecord.fetchOne(db, key: id), change.accountID == account,
                  change.kind == "skill", change.status == "pending", Self.validName(change.target),
                  let before = change.before, let after = change.after else { throw AgentLearningText.failure("Change not found.") }
            guard approve else {
                change.status = "discarded"
                return try change.update(db)
            }
            guard try !Self.locked(db, name: change.target, account: account) else { throw AgentLearningText.failure("Skill is locked.") }
            let directory = root.appending(path: change.target)
            let current = FileManager.default.fileExists(atPath: directory.path) ? try Self.package(directory) : AgentSkillSnapshot()
            guard try current == JSONDecoder().decode(AgentSkillSnapshot.self, from: Data(before.utf8))
            else { throw AgentLearningText.failure("Skill changed since this proposal; optimize it again.") }
            let updated = try JSONDecoder().decode(AgentSkillSnapshot.self, from: Data(after.utf8))
            try Self.validate(updated.files, name: change.target, validateContent: validateContent)
            try Self.replace(updated, at: directory)
            do {
                try Self.recordUsage(db, name: change.target, account: account, columns: ["patchCount"])
                change.status = "applied"
                try change.update(db)
            } catch {
                try Self.replace(current, at: directory)
                throw error
            }
        }
    }

}
