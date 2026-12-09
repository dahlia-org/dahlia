import DahliaFoundation
import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    import Synchronization
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    @MainActor
    struct LocalAccountAISettingsTests {
        @Test
        func imageAnalysisSettingsRemainAccountLocalAndDecodeLegacyPreferences() throws {
            let suite = "ImageAnalysisSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Images", createdAt: .now, lastOpenedAt: .now)
            var account = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults))
            account.imageAnalysis = .init(enabled: false, model: "vision-model", reasoningEffort: "high")
            account.save(connectionID: nil, defaults: PreferencesAccess(defaults: defaults))
            let restored = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults))
            #expect(restored.imageAnalysis == account.imageAnalysis)
            #expect(restored.generationSettings(outputLanguage: .en).imageAnalysis == account.imageAnalysis)
            var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(account)) as? [String: Any])
            legacy.removeValue(forKey: "savedImageAnalysis")
            let decoded = try JSONDecoder().decode(AccountInferenceSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(decoded.imageAnalysis.enabled)
            #expect(decoded.imageAnalysis.model == nil)
            #expect(decoded.imageAnalysis.reasoningEffort == nil)
            let legacyImage = try JSONDecoder().decode(
                WorkspaceGenerationSettings.ImageAnalysis.self,
                from: Data(#"{"enabled":true,"model":"gpt-6-luna"}"#.utf8)
            )
            #expect(legacyImage.reasoningEffort == nil)
            #expect(try JSONDecoder().decode(WorkspaceGenerationSettings.self, from: Data("{}".utf8)).imageAnalysis.enabled)
        }

        @Test
        func imageAnalysisPrefersTheGatewaysDefaultModel() throws {
            let suite = "DatabricksDefaults-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Databricks", createdAt: .now, lastOpenedAt: .now)
            let account = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults))
            // Image analysis saves no model: it prefers Haiku while Haiku is on, and another listed model once it is off.
            #expect(account.imageAnalysis.model == nil)
            let model = { (reference: String) in
                AIModel(
                    id: reference, model: reference, displayName: reference, description: "", hidden: false, isDefault: false,
                    supportedReasoningEfforts: [], defaultReasoningEffort: "low", inputModalities: ["text", "image"]
                )
            }
            let haiku = model("databricks/system.ai.claude-haiku-5-5")
            let luna = model("databricks/system.ai.gpt-6-luna")
            #expect(ScreenshotAnalysisService.defaultModel(in: [luna, haiku]) == haiku.model)
            #expect(ScreenshotAnalysisService.defaultModel(in: [luna]) == luna.model)
            // With Haiku turned off and no preferred model on, the first listed model that takes images serves.
            let opus = model("databricks/system.ai.claude-opus-5-5")
            #expect(ScreenshotAnalysisService.defaultModel(in: [opus]) == opus.model)
            // A bare preference resolves to the account's own provider before a workspace added in Agents settings.
            let workspaceLuna = model("dbc-1.cloud.databricks.com/system.ai.gpt-6-luna")
            let subscriptionLuna = model("openai/gpt-6-luna")
            #expect(ScreenshotAnalysisService.defaultModel(in: [workspaceLuna, subscriptionLuna]) == subscriptionLuna.model)
            #expect(PiRuntimeService.matchingModel("gpt-6-luna", in: [workspaceLuna]) == workspaceLuna)
            // A later preference the account's own provider serves wins over an earlier one only a workspace serves.
            let subscriptionHaiku = model("anthropic/claude-haiku-5-5")
            #expect(ScreenshotAnalysisService.defaultModel(in: [workspaceLuna, subscriptionHaiku]) == subscriptionHaiku.model)
            #expect(ScreenshotAnalysisService.defaultModel(in: [workspaceLuna, opus]) == opus.model)
            // A preferred model the gateway lists as text-only is passed over for one that takes images.
            let textHaiku = AIModel(
                id: haiku.model, model: haiku.model, displayName: haiku.model, description: "", hidden: false, isDefault: false,
                supportedReasoningEfforts: [], defaultReasoningEffort: "low", inputModalities: ["text"]
            )
            #expect(ScreenshotAnalysisService.defaultModel(in: [textHaiku, opus]) == opus.model)
            // With no listed default, the bare preference stays, not a gateway model another account cannot have.
            #expect(ScreenshotAnalysisService.defaultModel(in: []) == "gpt-6-luna")

            // A model the workspace already chose stays, and other accounts keep their defaults.
            var chosen = workspace
            chosen.generationSettings.local.model = "databricks/system.ai.claude-opus-5-5"
            #expect(AccountInferenceSettings(workspace: chosen, defaults: PreferencesAccess(defaults: defaults)).local
                .model == "databricks/system.ai.claude-opus-5-5")
            let local = WorkspaceRecord(id: .v7(), path: nil, name: "Local", createdAt: .now, lastOpenedAt: .now)
            #expect(AccountInferenceSettings(workspace: local, defaults: PreferencesAccess(defaults: defaults)).imageAnalysis.model == nil)
        }

        @Test
        func legacySelectionSettingsMigrateToUnifiedImageAnalysis() throws {
            let server = try JSONDecoder().decode(
                WorkspaceGenerationSettings.self,
                from: Data(#"{"imageAnalysis":{"enabled":false},"screenshotSelection":{"model":"server-model","reasoningEffort":"high"}}"#.utf8)
            )
            #expect(server.imageAnalysis == .init(enabled: false, model: "server-model", reasoningEffort: "high"))
            let encoded = try JSONEncoder().encode(server)
            let json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            #expect(json["screenshotSelection"] == nil)
            #expect(try JSONDecoder().decode(WorkspaceGenerationSettings.self, from: encoded) == server)

            let suite = "UnifiedImageSettings-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Images", createdAt: .now, lastOpenedAt: .now)
            let account = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults))
            var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(account)) as? [String: Any])
            legacy["savedImageAnalysis"] = ["enabled": false]
            legacy["savedScreenshotSelection"] = ["model": "legacy-selection", "reasoningEffort": "high"]
            var migrated = try JSONDecoder().decode(AccountInferenceSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(migrated.imageAnalysis == .init(enabled: false, model: "legacy-selection", reasoningEffort: "high"))
            migrated.imageAnalysis = .init(enabled: false, model: "unified-model", reasoningEffort: "low")
            migrated.save(connectionID: nil, defaults: PreferencesAccess(defaults: defaults))
            #expect(AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults)).imageAnalysis == migrated
                .imageAnalysis)

            legacy["savedImageAnalysis"] = ["enabled": true, "model": "analysis-model", "reasoningEffort": "low"]
            let preferred = try JSONDecoder().decode(AccountInferenceSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(preferred.imageAnalysis.model == "analysis-model")
            #expect(preferred.imageAnalysis.reasoningEffort == "low")
        }

        @Test
        func inheritsTheLatestLocalWorkspaceOnceAndKeepsExplicitChangesAfterRestart() async throws {
            let suiteName = "LocalAccountAISettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let database = try AppDatabaseManager(path: ":memory:")
            let older = makeWorkspace(openedAt: Date(timeIntervalSince1970: 1))
            var latest = makeWorkspace(openedAt: Date(timeIntervalSince1970: 2))
            latest.localProvider = .databricks
            latest.databricksProfile = "LOCAL"
            latest.summaryModelID = "latest-summary"
            latest.summaryReasoningEffort = "max"
            try await database.dbQueue.write { [latest] db in
                try older.insert(db)
                try latest.insert(db)
            }
            let model = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })

            model.configure(dbQueue: database.dataStore)
            try await model.inheritLocalAccountSettings(from: database.dataStore)
            try await model.inheritAccountInferenceSettings(from: database.dataStore)

            #expect(model.localAccountSettings == .init(provider: .databricks, databricksProfile: "LOCAL"))
            #expect(defaults.string(forKey: LocalAccountAISettings.summaryModelKey) == nil)
            #expect(defaults.string(forKey: LocalAccountAISettings.summaryReasoningEffortKey) == nil)
            model.databricksProfile = "CHANGED"
            let restored = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })
            restored.configure(dbQueue: database.dataStore)
            try await restored.inheritLocalAccountSettings(from: database.dataStore)
            #expect(restored.localAccountSettings == .init(provider: .databricks, databricksProfile: "CHANGED"))
            let storedProfile = try await database.dbQueue.read { [id = latest.id] db in
                try WorkspaceRecord.fetchOne(db, key: id)?.databricksProfile
            }
            #expect(storedProfile == "LOCAL")
        }

        @Test(arguments: [false, true])
        func retainsTheExistingAppSettingsWithoutBackfilledWorkspace(hasWorkspace: Bool) async throws {
            let suiteName = "LocalAccountAISettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            defaults.set(AIAccountProvider.databricks.rawValue, forKey: LocalAccountAISettings.providerKey)
            defaults.set("LEGACY", forKey: LocalAccountAISettings.databricksProfileKey)
            let database = try AppDatabaseManager(path: ":memory:")
            if hasWorkspace {
                var pending = makeWorkspace(openedAt: .now)
                pending.aiSettingsBackfilled = false
                let workspace = pending
                try await database.dbQueue.write { db in try workspace.insert(db) }
            }
            let model = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })

            model.configure(dbQueue: database.dataStore)
            try await model.inheritLocalAccountSettings(from: database.dataStore)
            try await model.inheritAccountInferenceSettings(from: database.dataStore)

            #expect(model.localAccountSettings == .init(provider: .databricks, databricksProfile: "LEGACY"))
            #expect(defaults.bool(forKey: LocalAccountAISettings.migrationKey))
            #expect(!defaults.bool(forKey: LocalAccountAISettings.summaryMigrationKey))
        }

        @Test
        func successfulDatabricksActivationClearsTheMissingConnectionError() async throws {
            let suiteName = "LocalAccountAISettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let model = WorkspaceAISettingsModel(setupDefaults: defaults) { snapshot in
                if snapshot.localProvider == .databricks, snapshot.databricksProfile.isEmpty {
                    throw AIConfigurationError.databricksProfileRequired
                }
            }
            model.activate(workspace: makeWorkspace(openedAt: .now))
            #expect(await model.waitForRuntimeContext())

            model.localProvider = .databricks
            #expect(await !model.waitForRuntimeContext())
            #expect(model.errorMessage != nil)

            model.databricksProfile = "CONNECTED"
            #expect(await model.waitForRuntimeContext())
            #expect(model.errorMessage == nil)
        }

        @Test
        func runtimeRecoveryDoesNotClearAWorkspacePersistenceError() async throws {
            let suiteName = "LocalAccountAISettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = makeWorkspace(openedAt: .now)
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try db
                    .execute(
                        sql: "CREATE TRIGGER fail_ai_settings_update BEFORE UPDATE ON workspaces BEGIN SELECT RAISE(ABORT, 'test persistence failure'); END"
                    )
            }
            let activations = Mutex(0)
            let model = WorkspaceAISettingsModel(setupDefaults: defaults) { _ in
                activations.withLock { $0 += 1 }
            }
            model.configure(dbQueue: database.dataStore)
            model.activate(workspace: workspace)
            #expect(await model.waitForRuntimeContext())

            model.generationSettings.outputLanguage = .fr

            #expect(await pollUntil { activations.withLock { $0 == 2 } })
            #expect(await model.waitForRuntimeContext())
            #expect(model.errorMessage != nil)
        }

        @Test
        func failedBackfillDoesNotDisableSubsequentSettingsPersistence() async throws {
            let suiteName = "LocalAccountAISettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            var workspace = makeWorkspace(openedAt: .now)
            workspace.aiSettingsBackfilled = false
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let model = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })
            model.configure(dbQueue: database.dataStore)
            try await database.dbQueue.write { db in
                try db.execute(sql: "CREATE TRIGGER fail_backfill BEFORE UPDATE ON workspaces BEGIN SELECT RAISE(ABORT, 'test failure'); END")
            }

            await #expect(throws: DatabaseError.self) {
                try await WorkspaceStore(database: repository).backfillWorkspaceAISettings(.init(
                    chatModelID: "legacy", chatReasoningEffort: "high"
                ))
            }
            #expect(!defaults.bool(forKey: LocalAccountAISettings.migrationKey))
            try await database.dbQueue.write { db in
                try db.execute(sql: "DROP TRIGGER fail_backfill")
            }
            model.activate(workspace: workspace)
            model.summaryModelID = "updated"
            model.chatReasoningEffort = "low"

            let restored = AccountInferenceSettings(workspace: workspace, defaults: PreferencesAccess(defaults: defaults))
            #expect(restored.local.model == "updated")
            #expect(restored.chatReasoningEffort == "low")
            let storedModel = try await database.dbQueue.read { [id = workspace.id] db in
                try WorkspaceRecord.fetchOne(db, key: id)?.summaryModelID
            }
            #expect(storedModel == workspace.summaryModelID)

        }

        @Test
        func savingModelSettingsPreservesLegacyProviderColumns() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let repository = database.dbQueue
            var workspace = makeWorkspace(openedAt: .now)
            workspace.localProvider = .databricks
            workspace.databricksProfile = "OLD"
            try WorkspaceStore(database: repository).insertWorkspace(workspace)
            let suiteName = "LegacyProviderSnapshot.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }
            var snapshot = WorkspaceAISettingsSnapshot(
                workspace: workspace,
                localAccountSettings: .init(provider: .chatGPTSubscription, databricksProfile: ""),
                defaults: PreferencesAccess(defaults: defaults)
            )
            snapshot.generationSettings.local.model = "new-model"

            let updated = try #require(try await WorkspaceStore(database: repository).updateWorkspaceAISettings(snapshot))

            #expect(updated.localProvider == .databricks)
            #expect(updated.databricksProfile == "OLD")
            #expect(updated.summaryModelID == workspace.summaryModelID)
        }

        @Test
        func preferencesAreSharedAcrossWorkspacesButIsolatedAcrossMacs() async throws {
            let suite = "AccountInferenceSettingsTests-\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let database = try AppDatabaseManager(path: ":memory:")
            let older = makeWorkspace(openedAt: Date(timeIntervalSince1970: 1))
            var latest = makeWorkspace(openedAt: Date(timeIntervalSince1970: 2))
            latest.summaryModelID = "latest-model"
            latest.chatModelID = "latest-chat"
            latest.generationSettings.imageAnalysis = .init(enabled: false, model: "local-image", reasoningEffort: "high")
            latest.generationSettings.automaticProcessing = false
            latest.generationSettings.liveTranscriptDraft = true
            try await database.dbQueue.write { [latest] db in
                try older.insert(db)
                try latest.insert(db)
            }
            let model = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })
            try await model.inheritLocalAccountSettings(from: database.dataStore)
            try await model.inheritAccountInferenceSettings(from: database.dataStore)
            model.activate(workspace: older)
            #expect(model.summaryModelID == "latest-model")
            #expect(model.chatModelID == "latest-chat")
            #expect(model.generationSettings.imageAnalysis == latest.generationSettings.imageAnalysis)
            #expect(!model.generationSettings.automaticProcessing)
            #expect(model.generationSettings.liveTranscriptDraft)
            model.generationSettings.liveTranscriptDraft = false
            model.summaryModelID = "changed-model"
            model.chatModelID = "changed-chat"
            let changedImage = WorkspaceGenerationSettings.ImageAnalysis(enabled: true, model: "changed-image", reasoningEffort: "medium")
            model.generationSettings.imageAnalysis = changedImage
            model.activate(workspace: latest)
            #expect(model.summaryModelID == "changed-model")
            #expect(!model.generationSettings.liveTranscriptDraft)
            let canonicalDraft = try await database.dbQueue.read { [latest] db in
                try WorkspaceRecord.fetchOne(db, key: latest.id)?.generationSettings.liveTranscriptDraft
            }
            #expect(canonicalDraft == true)
            #expect(model.chatModelID == "changed-chat")
            #expect(model.generationSettings.imageAnalysis == changedImage)
            #expect(AccountInferenceSettings(workspace: older, defaults: PreferencesAccess(defaults: defaults)).local.model == "changed-model")
            let restored = WorkspaceAISettingsModel(setupDefaults: defaults, activateRuntime: { _ in })
            restored.activate(workspace: older)
            #expect(restored.summaryModelID == "changed-model")
            #expect(restored.generationSettings.imageAnalysis == changedImage)
            #expect(!restored.generationSettings.liveTranscriptDraft)
            // Clearing this Mac's preferences exposes the unchanged canonical defaults.
            defaults.removePersistentDomain(forName: suite)
            #expect(AccountInferenceSettings(workspace: latest, defaults: PreferencesAccess(defaults: defaults)).local.model == latest.summaryModelID)
        }

        private func makeWorkspace(openedAt: Date) -> WorkspaceRecord {
            WorkspaceRecord(id: .v7(), path: nil, name: "Local", createdAt: .now, lastOpenedAt: openedAt)
        }
    }
#endif
