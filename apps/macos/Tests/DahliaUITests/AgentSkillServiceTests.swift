import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import Testing
    @testable import DahliaUI

    struct AgentSkillServiceTests {
        private func setup() throws -> (AgentSkillService, any WriteDatabase, URL) {
            let db = try AppDatabaseManager(path: ":memory:").dbQueue
            let root = URL(fileURLWithPath: PiSandbox.realPath(FileManager.default.temporaryDirectory)).appending(path: "agent-skills-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            return (AgentSkillService(dbQueue: db), db, root)
        }

        private let content = "---\nname: sample\ndescription: Use when testing a reusable workflow.\n---\nRead the input and produce a result."
        private func operations(_ values: [[String: JSONValue]]) -> JSONValue { .object(["operations": .array(values.map(JSONValue.object))]) }
        private func create(_ text: String)
            -> [String: JSONValue] { ["action": .string("create"), "name": .string("sample"), "content": .string(text)] }

        @Test func analysisSkillIsVisibleOnlyDuringTheScopedCall() async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            let skill = try PiBundle.analysisSkill(resources: .testApplication)
            let listed = try await service.execute(
                "skills_list", payload: .object([:]), account: "a", root: root, thread: nil, agentSkills: [skill]
            )
            #expect(listed.objectValue?["count"] == .number(1))
            let referencePath = "references/assessment.md"
            let reference = try await service.execute(
                "skill_view", payload: .object(["name": .string("account-analysis"), "file_path": .string(referencePath)]),
                account: "a", root: root, thread: nil, agentSkills: [skill]
            )
            let expected = try String(contentsOf: skill.appending(path: referencePath), encoding: .utf8)
            #expect(!expected.isEmpty)
            #expect(reference.objectValue?["content"] == .string(expected))
            #expect(reference.objectValue?["linked_files"]?.objectValue?["references"]?.arrayValue?.contains(.string(referencePath)) == true)
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_view", payload: .object(["name": .string("account-analysis")]), account: "a", root: root, thread: nil
                )
            }
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_view", payload: .object(["name": .string("account-analysis"), "file_path": .string(referencePath)]),
                    account: "a", root: root, thread: nil
                )
            }
        }

        @Test(arguments: ["create", "patch", "write_file", "remove_file", "delete"])
        func privateSkillNamesCannotRedirectMutationsToSharedAccountFiles(action: String) async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            let accountRoot = root.appending(path: "account")
            let privateSkill = root.appending(path: "agent/sample")
            try FileManager.default.createDirectory(at: accountRoot, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: privateSkill, withIntermediateDirectories: true)
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: accountRoot, thread: nil)
            let accountFile = accountRoot.appending(path: "sample/SKILL.md")
            let accountNote = accountRoot.appending(path: "sample/notes.md")
            try Data("Shared note".utf8).write(to: accountNote)
            let privateContent = content + "\nPrivate agent instructions."
            let privateFile = privateSkill.appending(path: "SKILL.md")
            try Data(privateContent.utf8).write(to: privateFile)
            let viewed = try await service.execute(
                "skill_view", payload: .object(["name": .string("sample")]),
                account: "a", root: accountRoot, thread: nil, agentSkills: [privateSkill]
            )
            #expect(viewed.objectValue?["content"] == .string(privateContent))
            var errorMessage: String?
            do {
                _ = try await service.execute("skill_manage", payload: operations([[
                    "action": .string(action), "name": .string("sample"), "content": .string(content + "\nChanged"),
                    "file_path": .string(action == "write_file" || action == "remove_file" ? "notes.md" : "SKILL.md"),
                    "file_content": .string("Changed note"),
                ]]), account: "a", root: accountRoot, thread: nil, agentSkills: [privateSkill])
            } catch { errorMessage = error.localizedDescription }
            #expect(errorMessage == "Bundled and package skills are read-only. Create an account skill under a different name.")
            #expect(try String(contentsOf: accountFile, encoding: .utf8) == content)
            #expect(try String(contentsOf: accountNote, encoding: .utf8) == "Shared note")
            #expect(try String(contentsOf: privateFile, encoding: .utf8) == privateContent)

            // Settings deliberately targets the account copy, independently of the calling session's winner.
            let updated = content + "\nEdited in Settings."
            _ = try await service.manageAccountSkills(payload: operations([[
                "action": .string("patch"), "name": .string("sample"), "content": .string(updated),
            ]]), account: "a", root: accountRoot)
            let unscoped = try await service.execute(
                "skill_view", payload: .object(["name": .string("sample")]), account: "a", root: accountRoot, thread: nil
            )
            #expect(unscoped.objectValue?["content"] == .string(updated))
            #expect(try String(contentsOf: privateFile, encoding: .utf8) == privateContent)
        }

        @Test(arguments: ["bundled", "package"])
        func catalogWinnerIsPreservedWhenAnAccountSkillHasTheSameName(source: String) async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            let accountRoot = root.appending(path: "account")
            let selectedDirectory = root.appending(path: "\(source)/sample")
            let selectedFile = selectedDirectory.appending(path: "SKILL.md")
            let selectedDescription = "Use when testing a \(source) workflow."
            let selectedContent = content.replacingOccurrences(of: "reusable workflow", with: "\(source) workflow")
            try FileManager.default.createDirectory(at: selectedDirectory.appending(path: "references"), withIntermediateDirectories: true)
            try selectedContent.write(to: selectedFile, atomically: true, encoding: .utf8)
            try "Selected reference".write(to: selectedDirectory.appending(path: "references/api.md"), atomically: true, encoding: .utf8)
            try FileManager.default.createDirectory(at: accountRoot, withIntermediateDirectories: true)
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: accountRoot, thread: nil)
            await service.setCatalog([
                ChatSlashCommand(
                    name: "skill:sample",
                    description: selectedDescription,
                    source: "skill",
                    sourceInfo: .init(path: selectedFile.path)
                ),
            ], account: "a")

            let viewed = try await service.execute(
                "skill_view",
                payload: .object(["name": .string("sample")]),
                account: "a",
                root: accountRoot,
                thread: nil
            )
            #expect(viewed.objectValue?["content"] == .string(selectedContent))
            #expect(viewed.objectValue?["description"] == .string(selectedDescription))
            #expect(viewed.objectValue?["path"] == .string(selectedFile.path))
            let reference = try await service.execute(
                "skill_view", payload: .object(["name": .string("sample"), "file_path": .string("references/api.md")]),
                account: "a", root: accountRoot, thread: nil
            )
            #expect(reference.objectValue?["content"] == .string("Selected reference"))
            let listed = try await service.execute("skills_list", payload: .object([:]), account: "a", root: accountRoot, thread: nil)
            #expect(listed.objectValue?["skills"]?.arrayValue?.first?.objectValue?["description"] == .string(selectedDescription))
            await #expect(throws: (any Error).self) {
                try await service.execute("skill_manage", payload: operations([[
                    "action": .string("patch"), "name": .string("sample"), "content": .string(content + "\nChanged"),
                ]]), account: "a", root: accountRoot, thread: nil)
            }

            // A skill created during the process is still found before the next catalog refresh.
            let fresh = content.replacingOccurrences(of: "sample", with: "fresh")
            _ = try await service.execute("skill_manage", payload: operations([[
                "action": .string("create"), "name": .string("fresh"), "content": .string(fresh),
            ]]), account: "a", root: accountRoot, thread: nil)
            let newlyCreated = try await service.execute(
                "skill_view",
                payload: .object(["name": .string("fresh")]),
                account: "a",
                root: accountRoot,
                thread: nil
            )
            #expect(newlyCreated.objectValue?["content"] == .string(fresh))
        }

        @Test(arguments: ["patch", "delete"])
        func settingsCanChangeAccountSkillAfterCachedPackageIsRemoved(action: String) async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            let accountRoot = root.appending(path: "account")
            let package = root.appending(path: "package/sample")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let packageFile = package.appending(path: "SKILL.md")
            try content.write(to: packageFile, atomically: true, encoding: .utf8)
            await service.setCatalog([
                ChatSlashCommand(name: "skill:sample", description: "Package skill", source: "skill", sourceInfo: .init(path: packageFile.path)),
            ], account: "a")
            try FileManager.default.removeItem(at: package)
            let accountDirectory = accountRoot.appending(path: "sample")
            try FileManager.default.createDirectory(at: accountDirectory, withIntermediateDirectories: true)
            let accountFile = accountDirectory.appending(path: "SKILL.md")
            try content.write(to: accountFile, atomically: true, encoding: .utf8)
            let opened = try await service.editableSnapshot(name: "sample", account: "a", root: accountRoot)
            let changed = content + "\nEdited in Settings."
            _ = try await service.manageAccountSkills(
                payload: operations([[
                    "action": .string(action), "name": .string("sample"), "content": .string(changed),
                ]]), account: "a", root: accountRoot, expectedSnapshots: ["sample": opened]
            )
            if action == "patch" {
                #expect(try String(contentsOf: accountFile, encoding: .utf8) == changed)
            } else {
                #expect(!FileManager.default.fileExists(atPath: accountDirectory.path))
            }
            let change = try await db.read {
                try #require(try AgentLearningChangeRecord.fetchOne($0, sql: "SELECT * FROM agent_learning_changes WHERE accountID='a'"))
            }
            try await service.undo(id: change.id, account: "a", root: accountRoot)
            #expect(try await service.editableSnapshot(name: "sample", account: "a", root: accountRoot) == opened)
            #expect(!FileManager.default.fileExists(atPath: package.path))
        }

        @Test func settingsMutationsKeepLockAndPinProtection() async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let deletion = operations([["action": .string("delete"), "name": .string("sample")]])
            try await service.setLocked(name: "sample", account: "a", locked: true)
            await #expect(throws: (any Error).self) {
                try await service.manageAccountSkills(payload: deletion, account: "a", root: root)
            }
            try await service.setLocked(name: "sample", account: "a", locked: false)
            try await service.setCuratorManaged(name: "sample", account: "a", managed: true)
            try await service.setPinned(name: "sample", account: "a", pinned: true)
            await #expect(throws: (any Error).self) {
                try await service.manageAccountSkills(payload: deletion, account: "a", root: root)
            }
            #expect(try String(contentsOf: root.appending(path: "sample/SKILL.md"), encoding: .utf8) == content)
        }

        @Test func freshReadLockAndUndoPreserveLaterEdits() async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let patch = operations([[
                "name": .string("sample"),
                "action": .string("patch"),
                "old_string": .string("Read the input"),
                "new_string": .string("Validate the input"),
            ]])
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_manage",
                    payload: patch,
                    account: "a",
                    root: root,
                    thread: nil,
                    review: "r"
                )
            }
            _ = try await service.execute(
                "skill_view",
                payload: .object(["name": .string("sample")]),
                account: "a",
                root: root,
                thread: nil,
                review: "r"
            )
            _ = try await service.execute("skill_manage", payload: patch, account: "a", root: root, thread: nil, review: "r")
            let change = try await db.read {
                try #require(try AgentLearningChangeRecord.fetchOne(
                    $0,
                    sql: "SELECT * FROM agent_learning_changes WHERE reviewID='r'"
                ))
            }
            try await service.undo(id: change.id, account: "a", root: root)
            #expect(try String(contentsOf: root.appending(path: "sample/SKILL.md"), encoding: .utf8) == content)
            try await service.setLocked(name: "sample", account: "a", locked: true)
            await #expect(throws: (any Error).self) {
                try await service.execute("skill_manage", payload: patch, account: "a", root: root, thread: nil)
            }
        }

        @Test func optimizationWaitsForApprovalAndAppliesOnlyToTheProposedVersion() async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            try "binary".write(to: root.appending(path: "sample/assets.bin"), atomically: true, encoding: .utf8)
            let file = root.appending(path: "sample/SKILL.md")
            let before = try await service.editableSnapshot(name: "sample", account: "a", root: root)
            #expect(before.files["SKILL.md"] == Data(content.utf8))
            let evolved = "---\nname: sample\ndescription: Use when testing a reusable workflow.\n---\n\nValidate the input first.\n"
            let pending = { (run: String) in
                try await db.read {
                    try #require(try AgentLearningChangeRecord.fetchOne(
                        $0, sql: "SELECT * FROM agent_learning_changes WHERE reviewID=?", arguments: [run]
                    ))
                }
            }
            // A proposal never breaks the frontmatter and changes nothing until approved.
            await #expect(throws: (any Error).self) {
                try await service.proposeOptimization(
                    name: "sample",
                    content: "no frontmatter",
                    before: before,
                    account: "a",
                    root: root,
                    runID: "bad"
                )
            }
            try await service.proposeOptimization(name: "sample", content: evolved, before: before, account: "a", root: root, runID: "r1")
            #expect(try String(contentsOf: file, encoding: .utf8) == content)
            try await service.resolveProposal(id: pending("r1").id, account: "a", root: root, approve: false)
            #expect(try await pending("r1").status == "discarded")

            // An edit after the proposal makes it stale.
            try await service.proposeOptimization(name: "sample", content: evolved, before: before, account: "a", root: root, runID: "r2")
            try (content + "\nEdited.").write(to: file, atomically: true, encoding: .utf8)
            await #expect(throws: (any Error).self) {
                try await service.resolveProposal(id: pending("r2").id, account: "a", root: root, approve: true)
            }
            try content.write(to: file, atomically: true, encoding: .utf8)

            try await service.resolveProposal(id: pending("r2").id, account: "a", root: root, approve: true)
            #expect(try String(contentsOf: file, encoding: .utf8) == evolved)
            #expect(try String(contentsOf: root.appending(path: "sample/assets.bin"), encoding: .utf8) == "binary")
            try await service.undo(id: pending("r2").id, account: "a", root: root)
            #expect(try String(contentsOf: file, encoding: .utf8) == content)

            try await service.setLocked(name: "sample", account: "a", locked: true)
            await #expect(throws: (any Error).self) { try await service.editableSnapshot(name: "sample", account: "a", root: root) }
        }

        @Test(arguments: ["body", "support", "permissions"])
        func optimizationRejectsEditsMadeWhileTheModelWasRunning(change: String) async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let file = root.appending(path: "sample/SKILL.md")
            let before = try await service.editableSnapshot(name: "sample", account: "a", root: root)
            switch change {
            case "body": try (content + "\nNew user instructions.").write(to: file, atomically: true, encoding: .utf8)
            case "support": try Data([0, 255]).write(to: root.appending(path: "sample/asset.bin"))
            default: try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
            await #expect(throws: (any Error).self) {
                try await service.proposeOptimization(name: "sample", content: content, before: before, account: "a", root: root, runID: "stale")
            }
            #expect(try await db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM agent_learning_changes WHERE reviewID='stale'") } == 0)
        }

        @Test(arguments: ["body", "support", "permissions"])
        func editorSaveRejectsChangesAfterOpening(change: String) async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let file = root.appending(path: "sample/SKILL.md")
            let opened = try await service.editableSnapshot(name: "sample", account: "a", root: root)
            switch change {
            case "body": try (content + "\nNew instructions.").write(to: file, atomically: true, encoding: .utf8)
            case "support": try Data([0, 255]).write(to: root.appending(path: "sample/asset.bin"))
            default: try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
            let latest = try await service.editableSnapshot(name: "sample", account: "a", root: root)
            let patch = operations([["action": .string("patch"), "name": .string("sample"), "content": .string(content + "\nMy edits.")]])
            await #expect(throws: (any Error).self) {
                try await service.manageAccountSkills(
                    payload: patch,
                    account: "a",
                    root: root,
                    expectedSnapshots: ["sample": opened]
                )
            }
            #expect(try await service.editableSnapshot(name: "sample", account: "a", root: root) == latest)
            // Reloading the latest version allows an intentional save, keeping supporting bytes and permissions.
            _ = try await service.manageAccountSkills(
                payload: patch,
                account: "a",
                root: root,
                expectedSnapshots: ["sample": latest]
            )
            let saved = try await service.editableSnapshot(name: "sample", account: "a", root: root)
            #expect(saved.files["SKILL.md"] == Data((content + "\nMy edits.").utf8))
            #expect(saved.files["asset.bin"] == latest.files["asset.bin"])
            #expect(saved.modes == latest.modes)
        }

        @Test func curatorAdoptionAndSettingsDeleteAreReversible() async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let state = { try await #require(service.curationStates(account: "a").first { $0.name == "sample" }) }
            #expect(try await state().createdBy == "learn")
            try await service.setCuratorManaged(name: "sample", account: "a", managed: true)
            try await service.setPinned(name: "sample", account: "a", pinned: true)
            #expect(try await state().isCuratorManaged)
            #expect(try await state().pinned)
            // Taking it back clears the pin, which only managed skills may carry.
            try await service.setCuratorManaged(name: "sample", account: "a", managed: false)
            #expect(try await state().createdBy == "user")
            #expect(try await !state().pinned)

            _ = try await service.manageAccountSkills(
                payload: operations([["action": .string("delete"), "name": .string("sample")]]), account: "a", root: root
            )
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sample").path))
            let deletion = try await db.read {
                try #require(try AgentLearningChangeRecord.fetchOne($0, sql: "SELECT * FROM agent_learning_changes WHERE after IS NULL"))
            }
            try await service.undo(id: deletion.id, account: "a", root: root)
            #expect(try String(contentsOf: root.appending(path: "sample/SKILL.md"), encoding: .utf8) == content)
        }

        @Test func invalidBatchRollsBackAllSkillsAndRejectsTraversal() async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_manage",
                    payload: operations([
                        create(content),
                        [
                            "action": .string("write_file"),
                            "name": .string("sample"),
                            "file_path": .string("../auth.json"),
                            "file_content": .string("bad"),
                        ],
                    ]),
                    account: "a",
                    root: root,
                    thread: nil
                )
            }
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "sample").path))
            _ = try await service.execute("skill_manage", payload: operations([create(content)]), account: "a", root: root, thread: nil)
            let invalid = operations([["action": .string("patch"), "name": .string("sample"), "content": .string("missing frontmatter")]])
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_manage",
                    payload: invalid,
                    account: "a",
                    root: root,
                    thread: nil
                )
            }
            #expect(try String(contentsOf: root.appending(path: "sample/SKILL.md"), encoding: .utf8) == content)
        }

        @Test func packageEditsUndoAndRollbackPreserveBinaryAssetsAndExecutableModes() async throws {
            let (service, db, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            _ = try await service.execute("skill_manage", payload: operations([
                create(content),
                [
                    "action": .string("write_file"),
                    "name": .string("sample"),
                    "file_path": .string("scripts/tool.sh"),
                    "file_content": .string("#!/bin/sh\nexit 0\n"),
                ],
            ]), account: "a", root: root, thread: nil)
            let asset = root.appending(path: "sample/assets/image.png")
            let binary = Data([0x89, 0x50, 0x4E, 0x47, 0, 0xFF, 0x80])
            try FileManager.default.createDirectory(at: asset.deletingLastPathComponent(), withIntermediateDirectories: true)
            try binary.write(to: asset)
            let script = root.appending(path: "sample/scripts/tool.sh")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let patch = operations([["action": .string("patch"), "name": .string("sample"), "content": .string(content + "\nMore guidance.")]])
            _ = try await service.execute(
                "skill_view",
                payload: .object(["name": .string("sample")]),
                account: "a",
                root: root,
                thread: nil,
                review: "binary-review"
            )
            _ = try await service.execute("skill_manage", payload: patch, account: "a", root: root, thread: nil, review: "binary-review")
            #expect(FileManager.default.isExecutableFile(atPath: script.path))
            #expect(try Data(contentsOf: asset) == binary)
            let changes = AgentMemoryService(dbQueue: db)
            let edit = try #require(try changes.changes(account: "a").first)
            try await service.undo(id: edit.id, account: "a", root: root)
            #expect(FileManager.default.isExecutableFile(atPath: script.path))
            #expect(try Data(contentsOf: asset) == binary)
            _ = try await service.execute(
                "skill_manage",
                payload: operations([["action": .string("delete"), "name": .string("sample")]]),
                account: "a",
                root: root,
                thread: nil
            )
            let deletion = try #require(try changes.changes(account: "a").first)
            #expect(!FileManager.default.fileExists(atPath: script.path))
            #expect(!FileManager.default.fileExists(atPath: asset.path))
            try await service.undo(id: deletion.id, account: "a", root: root)
            #expect(FileManager.default.isExecutableFile(atPath: script.path))
            #expect(try Data(contentsOf: asset) == binary)
            _ = try await service.execute("skill_manage", payload: patch, account: "a", root: root, thread: nil)
            let latest = try #require(try changes.changes(account: "a").first)
            try Data([0xFF, 1]).write(to: asset)
            await #expect(throws: (any Error).self) { try await service.undo(id: latest.id, account: "a", root: root) }
            #expect(try Data(contentsOf: asset) == Data([0xFF, 1]))
            try binary.write(to: asset)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            await #expect(throws: (any Error).self) { try await service.undo(id: latest.id, account: "a", root: root) }
            #expect(try (FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? NSNumber)?.intValue == 0o700)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            try await db
                .write {
                    try $0
                        .execute(
                            sql: "CREATE TRIGGER fail_skill_ledger BEFORE INSERT ON agent_learning_changes BEGIN SELECT RAISE(ABORT,'test failure'); END"
                        )
                }
            let main = root.appending(path: "sample/SKILL.md")
            let before = try String(contentsOf: main, encoding: .utf8)
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_manage",
                    payload: operations([["action": .string("patch"), "name": .string("sample"), "content": .string(content + "\nFailed change.")]]),
                    account: "a",
                    root: root,
                    thread: nil
                )
            }
            #expect(try String(contentsOf: main, encoding: .utf8) == before)
            #expect(FileManager.default.isExecutableFile(atPath: script.path))
            #expect(try Data(contentsOf: asset) == binary)
        }

        @Test func externalSkillDeletionRequiresAgentOwnership() async throws {
            let (service, _, root) = try setup()
            defer { try? FileManager.default.removeItem(at: root) }
            let directory = root.appending(path: "sample")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: directory.appending(path: "SKILL.md"))
            _ = try await service.execute(
                "skill_view",
                payload: .object(["name": .string("sample")]),
                account: "a",
                root: root,
                thread: nil,
                review: "r"
            )
            await #expect(throws: (any Error).self) {
                try await service.execute(
                    "skill_manage",
                    payload: operations([["action": .string("delete"), "name": .string("sample")]]),
                    account: "a",
                    root: root,
                    thread: nil,
                    review: "r"
                )
            }
            #expect(FileManager.default.fileExists(atPath: directory.path))
        }
    }
#endif
