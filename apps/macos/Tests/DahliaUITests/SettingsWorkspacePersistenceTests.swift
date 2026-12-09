import DahliaAI
import DahliaProviderAccounts
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import GRDB
    import os
    import Testing
    @testable import DahliaUI

    @MainActor
    struct SettingsWorkspacePersistenceTests {
        @MainActor private struct Fixture {
            let database: AppDatabaseManager
            let model: WorkspaceAISettingsModel
            let workspace: WorkspaceRecord
            let defaults: UserDefaults
            let suite: String

            init() async throws {
                database = try await Task.detached { try AppDatabaseManager(path: ":memory:") }.value
                suite = "SettingsPersistence-\(UUID())"
                defaults = try #require(UserDefaults(suiteName: suite))
                model = WorkspaceAISettingsModel(
                    setupDefaults: defaults, activateRuntime: { _ in },
                    databricksService: DatabricksOAuthService(
                        directory: TestProviderAccounts.directory,
                        storage: DatabricksTestStorage().storage,
                        authorize: { _ in throw OAuthError.browserCouldNotOpen }
                    )
                )
                workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Target", createdAt: .now, lastOpenedAt: .now)
                let record = workspace
                try await database.dbQueue.write { try record.insert($0) }
                model.configure(dbQueue: database.dataStore)
                model.activate(workspace: workspace)
            }

            func close() {
                model.clear()
                defaults.removePersistentDomain(forName: suite)
            }

            func tool() -> SettingsToolService {
                SettingsToolService(
                    runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                    chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                    catalog: [SettingsCatalog.workspaceOutputLanguage { model }],
                    agents: { [] },
                    workspaceID: { model.workspaceID },
                    show: { _, _ in }
                )
            }

            func prepare(_ tool: SettingsToolService) async throws -> JSONValue {
                try #require(await tool.prepare(.object(["changes": .array([.object([
                    "id": .string("workspace.outputLanguage"), "workspace": .string(workspace.id.uuidString), "value": .string("en"),
                ])])]), threadID: "turn").objectValue?["request_id"])
            }

            func storedLanguage() async throws -> SummaryLanguage {
                let id = workspace.id
                return try #require(try await database.dbQueue.read { try WorkspaceRecord.fetchOne($0, key: id) }).generationSettings.outputLanguage
            }
        }

        @Test func appliedMeansTheLanguageIsPersistedAndTheOpenSettingsOwnerUpdated() async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let tool = fixture.tool()
            let request = try await fixture.prepare(tool)
            let result = await tool.commit(.object(["request_id": request, "approved": .bool(true)]), threadID: "turn")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("applied"))
            #expect(try await fixture.storedLanguage() == .en)
            #expect(fixture.model.generationSettings.outputLanguage == .en)
        }

        @Test func aFailedSaveNeverReportsAppliedOrChangesTheDisplayedLanguage() async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let tool = fixture.tool()
            let request = try await fixture.prepare(tool)
            try await fixture.database.dbQueue.write { db in
                try db.execute(sql: "CREATE TRIGGER reject_settings BEFORE UPDATE ON workspaces BEGIN SELECT RAISE(ABORT, 'test save failure'); END")
            }
            let result = await tool.commit(.object(["request_id": request, "approved": .bool(true)]), threadID: "turn")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("failed"))
            #expect(try await fixture.storedLanguage() == .ja)
            #expect(fixture.model.generationSettings.outputLanguage == .ja)
        }

        @Test func aQueuedUIEditIsSavedBeforeTheApprovedWriteIsChecked() async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let tool = fixture.tool()
            let request = try await fixture.prepare(tool)
            fixture.model.generationSettings.outputLanguage = .de
            let result = await tool.commit(.object(["request_id": request, "approved": .bool(true)]), threadID: "turn")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("changed"))
            #expect(try await fixture.storedLanguage() == .de)
            #expect(fixture.model.generationSettings.outputLanguage == .de)
        }

        @Test func aCancelledWorkspaceCommitDoesNotSave() async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let tool = fixture.tool()
            let request = try await fixture.prepare(tool)
            let commit = Task { @MainActor in
                withUnsafeCurrentTask { $0?.cancel() }
                return await tool.commit(.object(["request_id": request, "approved": .bool(true)]), threadID: "turn")
            }
            let result = await commit.value
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("failed"))
            #expect(try await fixture.storedLanguage() == .ja)
        }

        @Test func aPersistedConflictIsNotOverwrittenAndADifferentWorkspaceIsNotChanged() async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let id = fixture.workspace.id
            let repository = fixture.database.dbQueue
            _ = try await WorkspaceStore(database: repository).updateWorkspaceOutputLanguage(id: id, language: .fr)
            #expect(try await WorkspaceStore(database: repository).updateWorkspaceOutputLanguage(id: id, language: .en, expected: .ja) == nil)
            #expect(try await fixture.storedLanguage() == .fr)

            let other = WorkspaceRecord(id: .v7(), path: nil, name: "Other", createdAt: .now, lastOpenedAt: .now)
            try await fixture.database.dbQueue.write { try other.insert($0) }
            fixture.model.activate(workspace: other)
            #expect(try await !fixture.model.setOutputLanguage(.en, workspaceID: id, expected: .fr))
            #expect(try await fixture.storedLanguage() == .fr)
            #expect(fixture.model.generationSettings.outputLanguage == .ja)
        }

        @Test(arguments: ["switch", "clear", "reactivate", "cancel", "stay"])
        func activationIsCheckedWhenTheQueuedTransactionRuns(action: String) async throws {
            let fixture = try await Fixture()
            defer { fixture.close() }
            let other = WorkspaceRecord(id: .v7(), path: nil, name: "Other", createdAt: .now, lastOpenedAt: .now)
            try await fixture.database.dbQueue.write { try other.insert($0) }
            let tool = fixture.tool()
            let request = try await fixture.prepare(tool)
            let gate = TransactionGate()
            // Stop the writer at BEGIN, before the repository's transaction closure executes.
            try await fixture.database.dbQueue.writer.writeWithoutTransaction { db in
                db.trace { event in
                    if case let .statement(statement) = event, statement.sql.hasPrefix("BEGIN IMMEDIATE") { gate.blockOnce() }
                }
            }
            let commit = Task { await tool.commit(.object(["request_id": request, "approved": .bool(true)]), threadID: "turn") }
            defer { gate.release.signal() }
            let started = await pollUntil { gate.started.withLock { $0 } }
            #expect(started)
            if started {
                switch action {
                case "clear": fixture.model.clear()
                case "reactivate":
                    fixture.model.activate(workspace: other)
                    fixture.model.activate(workspace: fixture.workspace)
                case "switch": fixture.model.activate(workspace: other)
                case "cancel": commit.cancel()
                default: break
                }
            }
            gate.release.signal()
            let result = await commit.value
            let status = result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"]
            #expect(status == .string(action == "stay" ? "applied" : action == "cancel" ? "failed" : "changed"))
            #expect(try await fixture.storedLanguage() == (action == "stay" ? .en : .ja))
            let otherID = other.id
            let storedOther = try await fixture.database.dbQueue.read { try WorkspaceRecord.fetchOne($0, key: otherID) }
            #expect(storedOther?.generationSettings.outputLanguage == .ja)
        }
    }

    private final class TransactionGate: Sendable {
        let started = OSAllocatedUnfairLock(initialState: false)
        let release = DispatchSemaphore(value: 0)

        func blockOnce() {
            let first = started.withLock { started in
                guard !started else { return false }
                started = true
                return true
            }
            if first { release.wait() } // Only GRDB's writer thread waits; MainActor remains available.
        }
    }
#endif
