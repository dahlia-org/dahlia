import DahliaStorage
@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaUI

    @MainActor
    struct SettingsToolServiceTests {
        private let fixture: SettingsCatalogFixture
        private var catalog: SettingsCatalog { fixture.catalog }

        init() throws { fixture = try SettingsCatalogFixture() }

        /// Stands in for app settings, so tests never touch the user's.
        @MainActor
        final class Values {
            var values: [String: JSONValue] = ["test.theme": .string("light"), "test.flag": .bool(false), "test.locked": .number(7)]
        }

        actor Agents {
            var settings: AgentSettings
            let record: AgentRecord

            init() {
                record = AgentRecord(
                    id: "agent-1", name: "Helper", directory: "helper", avatar: "mascot:E1", color: "#b3dbf4",
                    createdAt: .now, updatedAt: .now
                )
                settings = AgentSettings(language: "japanese")
            }

            func records() -> [AgentRecord] {
                var record = record
                record.settings = settings
                return [record]
            }

            func change(_ update: @Sendable (inout AgentSettings) throws -> Void) throws {
                var copy = settings
                try update(&copy)
                settings = copy
            }

            func set(_ language: String?) { settings.language = language }
        }

        private nonisolated static func model(
            _ reference: String = "model-one", efforts: [String] = ["low", "high"], images: Bool = false
        ) -> AIModel { AIModel(
            id: "m1", model: reference, displayName: "One", description: "", hidden: false, isDefault: true,
            supportedReasoningEfforts: efforts.map { ReasoningEffortOption(reasoningEffort: $0, description: "") },
            defaultReasoningEffort: "low", inputModalities: images ? ["text", "image"] : ["text"]
        ) }

        private func entry(
            _ id: String, _ kind: SettingsCatalogDomain.Kind, rule: SettingsCatalogDomain.Rule? = nil, values: Values
        ) -> SettingsCatalogDomain {
            var write: (@MainActor @Sendable (JSONValue) throws -> Void)?
            if rule == nil { write = { @MainActor value in values.values[id] = value } }
            return SettingsCatalogDomain(
                id: id, scope: .app, name: id, detail: "", location: "Settings → Test", page: .general, kind: kind,
                defaultValue: nil, rule: rule, applies: SettingsCatalog.now, title: { "Label \(id)" },
                access: .main(read: { values.values[id] ?? .null }, write: write)
            )
        }

        private func service(_ values: Values, agents: Agents = Agents()) -> SettingsToolService {
            let model = SettingsCatalogDomain(
                id: "test.model", scope: .app, name: "model", detail: "", location: "", page: .general, kind: .model(images: false),
                defaultValue: "model-one", rule: nil, applies: SettingsCatalog.now, title: { "Model" },
                access: .main(read: { values.values["test.model"] ?? .string("model-one") }, write: { values.values["test.model"] = $0 })
            )
            let effort = SettingsCatalogDomain(
                id: "test.effort", scope: .app, name: "effort", detail: "", location: "", page: .general, kind: .effort(model: "test.model"),
                defaultValue: "low", rule: nil, applies: SettingsCatalog.now, title: { "Effort" },
                access: .main(read: { values.values["test.effort"] ?? .string("low") }, write: { values.values["test.effort"] = $0 })
            )
            let language = SettingsCatalogDomain(
                id: "agent.language", scope: .agent, name: "language", detail: "", location: "", page: nil,
                kind: .choice(["", "english", "japanese"]), defaultValue: "", rule: nil, applies: SettingsCatalog.nextAgentTurn,
                title: { "Language" },
                access: .agent(read: { .string($0.language ?? "") }, write: { $0.language = $1.stringValue?.nilIfBlank })
            )
            return SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.theme", .choice(["light", "dark"]), values: values), entry(
                        "test.flag",
                        .toggle,
                        values: values
                    ),
                    entry("test.locked", .number([7, 30]), rule: .irreversible, values: values), model, effort, language,
                ],
                models: { [Self.model()] },
                agents: { await agents.records() },
                changeAgent: { _, update in try await agents.change(update) },
                show: { _, _ in }
            )
        }

        private func changes(_ items: [[String: JSONValue]]) -> JSONValue {
            .object(["changes": .array(items.map(JSONValue.object))])
        }

        @Test func searchReturnsValuesAndWhyASettingIsReadOnly() async throws {
            let values = Values()
            let result = await service(values).search(.object(["query": .string("test")]))
            let settings = try #require(result.objectValue?["settings"]?.arrayValue).compactMap(\.objectValue)
            let theme = try #require(settings.first { $0["id"] == .string("test.theme") })
            #expect(theme["value"] == .string("light") && theme["changeable"] == .bool(true) && theme["label"] == .string("Label test.theme"))
            let locked = try #require(settings.first { $0["id"] == .string("test.locked") })
            #expect(locked["changeable"] == .bool(false) && locked["why_not"] == .string(SettingsCatalogDomain.Rule.irreversible.explanation))
        }

        @Test func aReadOnlyOrInvalidChangeLeavesEverySettingAsItWas() async {
            let values = Values()
            let tool = service(values)
            let refused = await tool.prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark")], ["id": .string("test.locked"), "value": .number(30)],
            ]), threadID: "t")
            #expect(refused.objectValue?["request_id"] == nil && refused.objectValue?["why_not"] != nil)
            let invalid = await tool.prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark")], ["id": .string("test.flag"), "value": .string("yes")],
            ]), threadID: "t")
            #expect(invalid.objectValue?["request_id"] == nil && invalid.objectValue?["error"] != nil)
            #expect(values.values["test.theme"] == .string("light") && values.values["test.locked"] == .number(7))
        }

        @Test(arguments: [Double(Int.max), -Double.greatestFiniteMagnitude, 1.5, 42])
        func numericExpectedValuesReturnAConflictWithoutChangingSettings(_ expected: Double) async {
            let values = Values()
            let result = await service(values).prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark"), "expected": .number(expected)],
            ]), threadID: "t")
            let text = Int(exactly: expected).map(String.init) ?? String(expected)
            #expect(result.objectValue?["request_id"] == nil)
            #expect(result.objectValue?["error"] == .string("test.theme is no longer \(text); nothing changed."))
            #expect(values.values["test.theme"] == .string("light"))
        }

        @Test func anApprovedChangeShowsBeforeAndAfterAndApplies() async throws {
            let values = Values()
            let tool = service(values)
            let prepared = try #require(await tool.prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark")], ["id": .string("test.flag"), "value": .bool(true)],
            ]), threadID: "t").objectValue)
            let approval = try #require(prepared["approval"]?.objectValue)
            #expect(approval["kind"] == .string("confirmation"))
            #expect(approval["message"] == .string("Label test.theme: light → dark\nLabel test.flag: false → true"))
            // Nothing is written before approval.
            #expect(values.values["test.theme"] == .string("light"))
            let result = try await tool.commit(.object(["request_id": #require(prepared["request_id"]), "approved": .bool(true)]), threadID: "t")
            let statuses = result.objectValue?["results"]?.arrayValue?.compactMap { $0.objectValue?["status"]?.stringValue }
            #expect(statuses == ["applied", "applied"])
            #expect(values.values["test.theme"] == .string("dark") && values.values["test.flag"] == .bool(true))
        }

        @Test func aDeclinedOrForeignRequestChangesNothing() async throws {
            let values = Values()
            let tool = service(values)
            let request = { await tool.prepare(self.changes([["id": .string("test.theme"), "value": .string("dark")]]), threadID: "t") }
            let declined = try #require(await request().objectValue?["request_id"])
            _ = await tool.commit(.object(["request_id": declined, "approved": .bool(false)]), threadID: "t")
            let foreign = try #require(await request().objectValue?["request_id"])
            let other = await tool.commit(.object(["request_id": foreign, "approved": .bool(true)]), threadID: "other")
            #expect(other.objectValue?["error"] != nil)
            #expect(values.values["test.theme"] == .string("light"))
        }

        /// The user changed one setting while the card was open: that one keeps the user's value, the other applies.
        @Test func aSettingChangedSinceTheCardKeepsTheUsersValue() async throws {
            let values = Values()
            let tool = service(values)
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark")], ["id": .string("test.flag"), "value": .bool(true)],
            ]), threadID: "t").objectValue?["request_id"])
            values.values["test.theme"] = .string("sepia")
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            let results = try #require(result.objectValue?["results"]?.arrayValue).compactMap(\.objectValue)
            #expect(results.map { $0["status"] } == [.string("changed"), .string("applied")])
            #expect(values.values["test.theme"] == .string("sepia") && values.values["test.flag"] == .bool(true))
        }

        /// Undo passes the after value as `expected`, so it does not undo a later change by the user.
        @Test func anUndoAfterTheUserChangedTheSettingChangesNothing() async {
            let values = Values()
            values.values["test.theme"] = .string("dark")
            let result = await service(values).prepare(changes([
                ["id": .string("test.theme"), "value": .string("dark"), "expected": .string("light")],
            ]), threadID: "t")
            #expect(result.objectValue?["request_id"] == nil && result.objectValue?["current"] == .string("dark"))
        }

        @Test func modelsAndEffortsComeFromTheModelsThisMacCanUse() async {
            let values = Values()
            let tool = service(values)
            let unknown = await tool.prepare(changes([["id": .string("test.model"), "value": .string("other")]]), threadID: "t")
            #expect(unknown.objectValue?["error"]?.stringValue?.contains("model-one") == true)
            let effort = await tool.prepare(changes([["id": .string("test.effort"), "value": .string("high")]]), threadID: "t")
            #expect(effort.objectValue?["request_id"] != nil)
            let unsupported = await tool.prepare(changes([["id": .string("test.effort"), "value": .string("max")]]), threadID: "t")
            #expect(unsupported.objectValue?["request_id"] == nil)
        }

        /// An agent's setting is checked inside the transaction that writes it.
        @Test func anAgentSettingChangedMeanwhileIsNotOverwritten() async throws {
            let values = Values()
            let agents = Agents()
            let tool = service(values, agents: agents)
            let missing = await tool.prepare(changes([["id": .string("agent.language"), "value": .string("english")]]), threadID: "t")
            #expect(missing.objectValue?["request_id"] == nil)
            let request = changes([["id": .string("agent.language"), "value": .string("english"), "agent": .string("helper")]])
            let applied = try #require(await tool.prepare(request, threadID: "t").objectValue?["request_id"])
            _ = await tool.commit(.object(["request_id": applied, "approved": .bool(true)]), threadID: "t")
            #expect(await agents.settings.language == "english")

            let back = changes([["id": .string("agent.language"), "value": .string("japanese"), "agent": .string("Helper")]])
            let stale = try #require(await tool.prepare(back, threadID: "t").objectValue?["request_id"])
            await agents.set(nil)
            let result = await tool.commit(.object(["request_id": stale, "approved": .bool(true)]), threadID: "t")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("changed"))
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["current"] == .string(""))
            #expect(await agents.settings.language == nil)
        }

        @Test func modelConflictAlsoPreservesTheDependentEffort() async throws {
            let values = Values()
            let tool = service(values)
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("model-one")],
                ["id": .string("test.effort"), "value": .string("high")],
            ]), threadID: "t").objectValue?["request_id"])
            values.values["test.model"] = .string("other")
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("changed"))
            #expect(values.values["test.effort"] == nil)
        }

        /// A fallback chosen for the old model never stays behind a model change, and never equals its model.
        @Test func modelChangeClearsAnUnnamedFallback() async throws {
            let values = Values()
            values.values["test.model"] = .string("model-one")
            values.values["test.fallback"] = .string("model-two")
            let available = [Self.model("model-one"), Self.model("model-two")]
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: false), values: values),
                    entry("test.fallback", .fallback(model: "test.model", images: false), values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let same = await tool.prepare(changes([["id": .string("test.fallback"), "value": .string("model-one")]]), threadID: "t")
            #expect(same.objectValue?["request_id"] == nil)
            let swapped = await tool.prepare(changes([["id": .string("test.model"), "value": .string("model-two")]]), threadID: "t")
            let id = try #require(swapped.objectValue?["request_id"])
            let approval = try #require(swapped.objectValue?["approval"]?.objectValue)
            let proposed = try #require(approval["arguments"]?.objectValue?["changes"]?.arrayValue)
            let fallback = try #require(proposed.compactMap(\.objectValue).first { $0["id"] == .string("test.fallback") })
            #expect(fallback["before"] == .string("model-two") && fallback["after"] == .string(""))
            #expect(approval["message"]?.stringValue?.contains("Label test.fallback:") == true)
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            #expect(values.values["test.model"] == .string("model-two"))
            #expect(values.values["test.fallback"] == .string(""))
            #expect(result.objectValue?["results"]?.arrayValue?.count == 2)
            let both = await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("model-one")],
                ["id": .string("test.fallback"), "value": .string("model-two")],
            ]), threadID: "t")
            #expect(both.objectValue?["request_id"] != nil)
        }

        @Test(arguments: ["test.fallback", "test.effort", ""])
        func undoUsesTheOriginalCompanionSnapshots(laterEdit: String) async throws {
            let values = Values()
            values.values["test.model"] = .string("model-one")
            values.values["test.fallback"] = .string("")
            values.values["test.effort"] = .string("low")
            let available = [Self.model("model-one"), Self.model("model-two")]
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: false), values: values),
                    entry("test.fallback", .fallback(model: "test.model", images: false), values: values),
                    entry("test.effort", .effort(model: "test.model"), values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("model-two")],
            ]), threadID: "t").objectValue?["request_id"])
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            let snapshots = try #require(result.objectValue?["results"]?.arrayValue).compactMap(\.objectValue)
            #expect(snapshots.count == 3)
            let laterValue: JSONValue = .string(laterEdit == "test.fallback" ? "model-one" : "high")
            if !laterEdit.isEmpty { values.values[laterEdit] = laterValue }
            let undoChanges = try snapshots.map { snapshot in
                try ["id": #require(snapshot["id"]), "value": #require(snapshot["before"]), "expected": #require(snapshot["after"])]
            }
            let undo = await tool.prepare(changes(undoChanges), threadID: "t")
            if laterEdit.isEmpty {
                let undoID = try #require(undo.objectValue?["request_id"])
                _ = await tool.commit(.object(["request_id": undoID, "approved": .bool(true)]), threadID: "t")
                #expect(values.values["test.model"] == .string("model-one"))
            } else {
                #expect(undo.objectValue?["request_id"] == nil)
                #expect(undo.objectValue?["current"] == laterValue)
                #expect(values.values["test.model"] == .string("model-two"))
                #expect(values.values[laterEdit] == laterValue)
            }
        }

        @Test(arguments: [false, true])
        func equivalentPrimaryModelsPreserveFallback(images: Bool) async throws {
            let values = Values()
            values.values["test.model"] = .string(images ? "" : "model-one")
            values.values["test.fallback"] = .string("provider/model-two")
            let available = [Self.model("provider/model-one", images: true), Self.model("provider/model-two", images: true)]
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: images), values: values),
                    entry("test.fallback", .fallback(model: "test.model", images: images), values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("provider/model-one")],
            ]), threadID: "t").objectValue?["request_id"])
            _ = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            #expect(values.values["test.model"] == .string("provider/model-one"))
            #expect(values.values["test.fallback"] == .string("provider/model-two"))
        }

        @Test func imageFallbackResolvesThePrimaryUsingImageCapabilities() async {
            let values = Values()
            values.values["test.model"] = .string("model-one")
            values.values["test.fallback"] = .string("")
            let available = [Self.model("text/model-one"), Self.model("image/model-one", images: true)]
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: true), values: values),
                    entry("test.fallback", .fallback(model: "test.model", images: true), values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let result = await tool.prepare(changes([
                ["id": .string("test.fallback"), "value": .string("image/model-one")],
            ]), threadID: "t")
            #expect(result.objectValue?["request_id"] == nil)
            #expect(result.objectValue?["error"]?.stringValue?.contains("must differ") == true)
        }

        @Test(arguments: ["unchanged", "beforePrepare", "afterPrepare"])
        func fallbackUndoTreatsAnUnavailablePrimaryAsAPrecondition(laterEdit: String) async throws {
            let values = Values()
            values.values["test.model"] = .string("unavailable-primary")
            values.values["test.fallback"] = .string("image/one")
            let available = ["image/one", "image/two", "image/three"].map { Self.model($0, images: true) }
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: true), values: values),
                    entry("test.fallback", .fallback(model: "test.model", images: true), values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let selection = await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("unavailable-primary")],
            ]), threadID: "t")
            #expect(selection.objectValue?["error"] != nil)
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.fallback"), "value": .string("image/two")],
            ]), threadID: "t").objectValue?["request_id"])
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            let snapshots = try #require(result.objectValue?["results"]?.arrayValue).compactMap(\.objectValue)
            let undoChanges = try snapshots.map { snapshot in
                try ["id": #require(snapshot["id"]), "value": #require(snapshot["before"]), "expected": #require(snapshot["after"])]
            }
            if laterEdit == "beforePrepare" { values.values["test.model"] = .string("image/three") }
            let undo = await tool.prepare(changes(undoChanges), threadID: "t")
            if laterEdit == "beforePrepare" {
                #expect(undo.objectValue?["request_id"] == nil)
                #expect(undo.objectValue?["current"] == .string("image/three"))
            } else {
                let undoID = try #require(undo.objectValue?["request_id"])
                if laterEdit == "afterPrepare" { values.values["test.model"] = .string("image/three") }
                let restored = await tool.commit(.object(["request_id": undoID, "approved": .bool(true)]), threadID: "t")
                let statuses = restored.objectValue?["results"]?.arrayValue?.compactMap { $0.objectValue?["status"]?.stringValue }
                #expect(statuses == (laterEdit == "unchanged" ? ["applied", "applied"] : ["changed", "changed"]))
            }
            #expect(values.values["test.fallback"] == .string(laterEdit == "unchanged" ? "image/one" : "image/two"))
            #expect(values.values["test.model"] == .string(laterEdit == "unchanged" ? "unavailable-primary" : "image/three"))
        }

        @Test(arguments: ["test.effort", "test.fallback"])
        func aNewPrimaryStillValidatesUnchangedCompanions(companion: String) async {
            let values = Values()
            values.values["test.model"] = .string("model-one")
            let kind: SettingsCatalogDomain.Kind = companion == "test.effort"
                ? .effort(model: "test.model") : .fallback(model: "test.model", images: false)
            let value: JSONValue = .string(companion == "test.effort" ? "low" : "model-two")
            values.values[companion] = value
            let available = [Self.model("model-one"), Self.model("model-two", efforts: ["high"])]
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [
                    entry("test.model", .model(images: false), values: values),
                    entry(companion, kind, values: values),
                ],
                models: { available },
                agents: { [] },
                show: { _, _ in }
            )
            let result = await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("model-two")],
                ["id": .string(companion), "value": value, "expected": value],
            ]), threadID: "t")
            #expect(result.objectValue?["request_id"] == nil)
            #expect(result.objectValue?["error"] != nil)
            #expect(values.values["test.model"] == .string("model-one"))
        }

        @Test func changingWorkspaceDoesNotWriteIntoTheNewWorkspace() async throws {
            let values = Values()
            var target: UUID? = UUID()
            var setting = entry("workspace.language", .choice(["light", "dark"]), values: values)
            setting = SettingsCatalogDomain(
                id: setting.id, scope: .workspace, name: setting.name, detail: "", location: "", page: .workspace,
                kind: setting.kind, defaultValue: nil, rule: nil, applies: "", title: setting.title, access: setting.access
            )
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [setting],
                agents: { [] },
                workspaceID: { target },
                show: { _, _ in }
            )
            let original = try #require(target)
            let id = try #require(await tool.prepare(changes([
                ["id": .string(setting.id), "value": .string("dark"), "workspace": .string(original.uuidString)],
            ]), threadID: "t").objectValue?["request_id"])
            target = UUID()
            let result = await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t")
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["status"] == .string("changed"))
            #expect(values.values[setting.id] == nil)
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["workspace"] == .string(original.uuidString))
            #expect(result.objectValue?["results"]?.arrayValue?.first?.objectValue?["current"] == nil)
            let staleUndo = await tool.prepare(changes([
                ["id": .string(setting.id), "value": .string("light"), "workspace": .string(original.uuidString), "expected": .string("other")],
            ]), threadID: "t")
            #expect(staleUndo.objectValue?["error"] != nil)
            #expect(staleUndo.objectValue?["current"] == nil)
        }

        @Test func cancelledCommitAndRetiredTurnCannotWrite() async throws {
            let values = Values()
            let tool = service(values)
            let id = try #require(await tool.prepare(changes([
                ["id": .string("test.flag"), "value": .bool(true)],
            ]), threadID: "turn-1").objectValue?["request_id"])
            let task = Task { @MainActor in
                withUnsafeCurrentTask { $0?.cancel() }
                return await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "turn-1")
            }
            _ = await task.value
            #expect(values.values["test.flag"] == .bool(false))
            let retired = try #require(await tool.prepare(changes([
                ["id": .string("test.flag"), "value": .bool(true)],
            ]), threadID: "turn-1").objectValue?["request_id"])
            tool.discard(threadID: "turn-1")
            let result = await tool.commit(.object(["request_id": retired, "approved": .bool(true)]), threadID: "turn-1")
            #expect(result.objectValue?["error"] != nil)
            #expect(values.values["test.flag"] == .bool(false))
        }

        @Test func openingWebSearchSelectsThePluginsTab() async throws {
            var selected: AgentSettingsView.Tab?
            let entry = try #require(catalog.entries.first { $0.id == "agents.webSearch" })
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [entry],
                show: { entry, _ in selected = entry.agentTab }
            )
            _ = await tool.open(.object(["id": .string(entry.id)]))
            #expect(selected == .packages)
        }

        @Test func bareSavedModelNamesResolveForEfforts() async {
            let values = Values()
            values.values["test.model"] = .string("model-one")
            let effort = entry("test.effort", .effort(model: "test.model"), values: values)
            let modelEntry = entry("test.model", .model(images: false), values: values)
            let available = Self.model("provider/model-one")
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [modelEntry, effort],
                models: { [available] },
                agents: { [] },
                show: { _, _ in }
            )
            let result = await tool.prepare(changes([
                ["id": .string("test.model"), "value": .string("model-one")],
                ["id": .string("test.effort"), "value": .string("high")],
            ]), threadID: "t")
            #expect(result.objectValue?["request_id"] != nil)
        }

        actor Gate {
            var entered = false
            var entryWaiter: CheckedContinuation<Void, Never>?
            var release: CheckedContinuation<Void, Never>?

            func suspend() async {
                entered = true
                entryWaiter?.resume()
                entryWaiter = nil
                await withCheckedContinuation { release = $0 }
            }

            func waitUntilEntered() async {
                if entered { return }
                await withCheckedContinuation { entryWaiter = $0 }
            }

            func resume() { release?.resume()
                release = nil
            }
        }

        @Test func cancellationWhileWaitingForTheAgentTransactionPreventsMutation() async throws {
            let agents = Agents()
            let gate = Gate()
            let language = try #require(catalog.entries.first { $0.id == "agent.language" })
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: [language],
                agents: { await agents.records() },
                changeAgent: { _, update in
                    await gate.suspend()
                    try await agents.change(update)
                },
                show: { _, _ in }
            )
            let id = try #require(await tool.prepare(changes([
                ["id": .string("agent.language"), "value": .string("english"), "agent": .string("Helper")],
            ]), threadID: "t").objectValue?["request_id"])
            let task = Task { await tool.commit(.object(["request_id": id, "approved": .bool(true)]), threadID: "t") }
            await gate.waitUntilEntered()
            task.cancel()
            await gate.resume()
            _ = await task.value
            #expect(await agents.settings.language == "japanese")
        }

        @Test func eachAgentsEffortUsesItsOwnProposedModel() async {
            let first = AgentRecord(id: "a", name: "A", directory: "a", avatar: "mascot:E1", color: "#b3dbf4", createdAt: .now, updatedAt: .now)
            let second = AgentRecord(id: "b", name: "B", directory: "b", avatar: "mascot:E1", color: "#b3dbf4", createdAt: .now, updatedAt: .now)
            let tool = SettingsToolService(
                runtime: TestPiRuntime { _ in TestPiTransport() }.service,
                chat: ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service),
                catalog: catalog.entries.filter { ["agent.intakeModel", "agent.intakeEffort"].contains($0.id) },
                models: { [Self.model("high-model", efforts: ["high"]), Self.model("low-model", efforts: ["low"])] },
                agents: { [first, second] },
                show: { _, _ in }
            )
            let result = await tool.prepare(changes([
                ["id": .string("agent.intakeModel"), "value": .string("high-model"), "agent": .string("A")],
                ["id": .string("agent.intakeEffort"), "value": .string("high"), "agent": .string("a")],
                ["id": .string("agent.intakeModel"), "value": .string("low-model"), "agent": .string("b")],
                ["id": .string("agent.intakeEffort"), "value": .string("low"), "agent": .string("B")],
            ]), threadID: "t")
            #expect(result.objectValue?["request_id"] != nil)
        }
    }
#endif
