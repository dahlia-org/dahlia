import DahliaRuntimeSupport
import Foundation

/// AI chat's settings tools: `settings_search`, `settings_set` (prepare, the chat's approval, then commit), and
/// `settings_open`. It reads and writes through the same settings Settings edits; the catalog decides what AI may change.
@MainActor
final class SettingsToolService {
    static let shared = SettingsToolService()

    struct Change: Sendable {
        let entry: SettingsCatalogEntry
        let agent: AgentRecord?
        let before: JSONValue
        let after: JSONValue
        let workspaceID: UUID?
    }

    private struct Pending {
        let threadID: String
        let groups: [[Change]]
    }

    private struct Conflict: Error {}

    private let catalog: [SettingsCatalogEntry]
    private let models: @Sendable () async throws -> [AIModel]
    private let agents: @Sendable () async throws -> [AgentRecord]
    private let changeAgent: @Sendable (String, @escaping @Sendable (inout AgentSettings) throws -> Void) async throws -> Void
    private let workspaceID: @MainActor () -> UUID?
    private let show: @MainActor (SettingsCatalogEntry, AgentRecord?) -> Void
    private var pending: [String: Pending] = [:]

    init(
        catalog: [SettingsCatalogEntry] = SettingsCatalog.entries,
        models: @escaping @Sendable () async throws -> [AIModel] = { try await PiRuntimeService.shared.models(forceRefresh: false) },
        agents: @escaping @Sendable () async throws -> [AgentRecord] = { try PiChatService.shared.agentRecords() },
        changeAgent: @escaping @Sendable (String, @escaping @Sendable (inout AgentSettings) throws -> Void) async throws -> Void = {
            try PiChatService.shared.changeAgentSettings($0, $1)
        },
        workspaceID: @escaping @MainActor () -> UUID? = { WorkspaceAISettingsModel.shared.workspaceID },
        show: @escaping @MainActor (SettingsCatalogEntry, AgentRecord?) -> Void = { entry, agent in
            if entry.page != nil {
                entry.openSettings(in: MainWindowNavigation.shared)
            } else if let agent {
                NotificationCenter.default.post(name: AgentLearningSettings.openAgent, object: agent, userInfo: ["settings": true])
            }
        }
    ) {
        self.catalog = catalog
        self.models = models
        self.agents = agents
        self.changeAgent = changeAgent
        self.show = show
        self.workspaceID = workspaceID
    }

    // MARK: settings_search

    func search(_ payload: JSONValue, approvalMethod: ChatApprovalMethod? = nil) async -> JSONValue {
        let object = payload.objectValue ?? [:]
        let words = (object["query"]?.stringValue ?? "").lowercased().split(whereSeparator: \.isWhitespace)
        let scope = object["scope"]?.stringValue.flatMap(SettingsCatalogEntry.Scope.init(rawValue:))
        let entries = catalog.filter { entry in
            let text = [entry.id, entry.name, entry.detail, entry.location, entry.title()].joined(separator: " ").lowercased()
            return (scope == nil || entry.scope == scope) && words.allSatisfy { text.contains($0) }
        }
        var allAgents: [AgentRecord] = []
        if entries.contains(where: { $0.scope == .agent }) { allAgents = await (try? agents()) ?? [] }
        let named = object["agent"]?.stringValue.flatMap { Self.agent($0, in: allAgents) }
        var available: [AIModel] = []
        if entries.contains(where: Self.listsModels) { available = await (try? models()) ?? [] }
        var results: [JSONValue] = []
        for entry in entries {
            var result = Self.describe(entry, models: available)
            if entry.scope == .workspace { result["workspace"] = workspaceID().map { .string($0.uuidString) } ?? .null }
            if entry.scope == .agent {
                let targets = named.map { [$0] } ?? allAgents
                result["values"] = .array(targets.map { agent in
                    .object([
                        "agent_id": .string(agent.id),
                        "name": .string(agent.name),
                        "value": (try? Self.read(entry, agent: agent)) ?? .null,
                    ])
                })
            } else {
                do {
                    result["value"] = entry.id == "agents.approvalMethod" ? approvalMethod.map { .string($0.rawValue) } ?? .null : try await read(
                        entry,
                        agent: nil
                    )
                } catch {
                    result["value"] = .null
                    result["error"] = .string(error.localizedDescription)
                }
            }
            if case let .effort(modelID) = entry.kind, let options = await efforts(modelSetting: modelID, agent: named, models: available) {
                result["options"] = .array(options.map(JSONValue.string))
            }
            results.append(.object(result))
        }
        return .object(["settings": .array(results)])
    }

    // MARK: settings_set

    /// Checks every change and reads the values it replaces. Nothing is written until `commit`.
    func prepare(_ payload: JSONValue, threadID: String) async -> JSONValue {
        do {
            let requests = payload.objectValue?["changes"]?.arrayValue ?? []
            guard !requests.isEmpty else { throw SettingsToolError("Name at least one change.") }
            let allAgents = await (try? agents()) ?? []
            // Only model and effort changes need the list; without it they fail and the others still apply.
            let needsModels = requests.contains { self.entry($0.objectValue?["id"]?.stringValue ?? "").map(Self.listsModels) ?? false }
            var available: [AIModel] = []
            if needsModels { available = await (try? models()) ?? [] }
            var changes: [Change] = []
            let targetWorkspace = workspaceID()
            for request in requests {
                let object = request.objectValue ?? [:]
                let id = object["id"]?.stringValue ?? ""
                guard let entry = self.entry(id) else { throw SettingsToolError("No setting \(id). Use settings_search.") }
                guard entry.isChangeable else { return Self.refusal(entry) }
                var agent: AgentRecord?
                if entry.scope == .agent {
                    guard let named = object["agent"]?.stringValue.flatMap({ Self.agent($0, in: allAgents) }) else {
                        throw SettingsToolError("\(id) needs the agent's name or ID.")
                    }
                    agent = named
                }
                try Self.checkWorkspace(object, entry: entry, target: targetWorkspace)
                let value = object["value"] ?? .null
                let before = try await read(entry, agent: agent)
                if let expected = object["expected"], expected != before {
                    return .object([
                        "error": .string("\(id) is no longer \(expected.displayText); nothing changed."),
                        "id": .string(id),
                        "current": before,
                    ])
                }
                if value != before || object["expected"] == nil {
                    try await validate(value, for: entry, agent: agent, changes: requests, agents: allAgents, models: available)
                }
                guard !changes.contains(where: { $0.entry.id == id && $0.agent?.id == agent?.id }) else {
                    throw SettingsToolError("Name each setting and target only once.")
                }
                changes.append(Change(
                    entry: entry,
                    agent: agent,
                    before: before,
                    after: value,
                    workspaceID: entry.scope == .workspace ? targetWorkspace : nil
                ))
            }
            guard changes.contains(where: { $0.before != $0.after }) else { return .object([
                "results": .array([]),
                "note": .string("Every setting already has that value."),
            ]) }
            let requestID = UUID.v7().uuidString
            var groups: [[Change]] = []
            for change in changes {
                let modelID = Self.modelSetting(change.entry)
                if let index = groups.firstIndex(where: {
                    $0.first?.agent?.id == change.agent?.id && Self.modelSetting($0[0].entry) == modelID
                }) { groups[index].append(change) } else { groups.append([change]) }
            }
            // Snapshot every setting of a model's group, even when only one was requested. A model change that does not
            // name its fallback clears it.
            for index in groups.indices {
                let first = groups[index][0]
                let modelID = Self.modelSetting(first.entry)
                let modelChanges = groups[index].contains { change in
                    guard change.entry.id == modelID, case let .model(images) = change.entry.kind else { return false }
                    return Self.modelID(change.before.stringValue ?? "", images: images, models: available)
                        != Self.modelID(change.after.stringValue ?? "", images: images, models: available)
                }
                let companions = catalog.filter { Self.modelSetting($0) == modelID && $0.scope == first.entry.scope }
                for companion in companions where !groups[index].contains(where: { $0.entry.id == companion.id }) {
                    let value = try await read(companion, agent: first.agent)
                    var after = value
                    if modelChanges, case .fallback = companion.kind { after = .string("") }
                    groups[index].append(Change(
                        entry: companion,
                        agent: first.agent,
                        before: value,
                        after: after,
                        workspaceID: first.workspaceID
                    ))
                }
                for change in groups[index]
                    where Self.modelSetting(change.entry) != change.entry.id && (modelChanges || change.before != change.after) {
                    let pair = groups[index].map { item -> JSONValue in
                        var object: [String: JSONValue] = ["id": .string(item.entry.id), "value": item.after]
                        if let agent = item.agent { object["agent"] = .string(agent.id) }
                        return .object(object)
                    }
                    try await validate(change.after, for: change.entry, agent: change.agent, changes: pair, agents: allAgents, models: available)
                }
            }
            try Task.checkCancellation()
            if changes.contains(where: { $0.workspaceID != nil }), workspaceID() != targetWorkspace { throw Conflict() }
            pending[requestID] = Pending(threadID: threadID, groups: groups)
            let proposedChanges = groups.flatMap(\.self).filter { $0.before != $0.after }
            return .object([
                "request_id": .string(requestID),
                "approval": .object([
                    "kind": .string("confirmation"),
                    "title": .string(L10n.settingsChangeApprovalTitle),
                    "message": .string(proposedChanges.map(Self.line).joined(separator: "\n")),
                    "arguments": .object([
                        "changes": .array(proposedChanges.map(Self.json)),
                        "reason": payload.objectValue?["reason"] ?? .null,
                    ]),
                ]),
            ])
        } catch {
            return .object(["error": .string(error.localizedDescription)])
        }
    }

    /// Writes each approved change only if the setting still has the value `prepare` read, so a change the user made
    /// meanwhile stays. Settings are independent, so one that changed does not hold back the others.
    func commit(_ payload: JSONValue, threadID: String) async -> JSONValue {
        let object = payload.objectValue ?? [:]
        guard let requestID = object["request_id"]?.stringValue, let request = pending.removeValue(forKey: requestID),
              request.threadID == threadID else { return .object(["error": .string("This change request expired.")]) }
        guard object["approved"]?.boolValue == true else {
            return .object(["declined": .bool(true), "note": .string("Nothing changed.")])
        }
        var results: [JSONValue] = []
        for group in request.groups {
            let status: String
            var failure: String?
            do {
                try Task.checkCancellation()
                try await write(group)
                status = "applied"
            } catch is Conflict {
                status = "changed"
            } catch {
                status = "failed"
                failure = error.localizedDescription
            }
            for change in group {
                var result = Self.json(change).objectValue ?? [:]
                result["status"] = .string(status)
                if status == "applied" { result["applies"] = .string(change.entry.applies) }
                if status == "changed" {
                    result["current"] = await currentValue(for: change)
                    result["note"] = .string("The target or a related setting changed; this group was not written.")
                }
                if let failure { result["error"] = .string(failure) }
                results.append(.object(result))
            }
        }
        return .object(["results": .array(results)])
    }

    // MARK: settings_open

    func open(_ payload: JSONValue) async -> JSONValue {
        let object = payload.objectValue ?? [:]
        let id = object["id"]?.stringValue ?? ""
        guard let entry = self.entry(id) else { return .object(["error": .string("No setting \(id). Use settings_search.")]) }
        if let instructions = entry.manualInstructions {
            return .object(["location": .string(entry.location), "note": .string(instructions)])
        }
        var agent: AgentRecord?
        if entry.page == nil {
            if let name = object["agent"]?.stringValue { agent = await Self.agent(name, in: (try? agents()) ?? []) }
            guard agent != nil else { return .object(["error": .string("\(id) needs the agent's name or ID.")]) }
        }
        guard !Task.isCancelled else { return .object(["error": .string("This turn has stopped.")]) }
        show(entry, agent)
        return .object(["opened": .string(entry.location), "label": .string(entry.title())])
    }

    // MARK: Values

    private func entry(_ id: String) -> SettingsCatalogEntry? {
        catalog.first { $0.id == id }
    }

    private func read(_ entry: SettingsCatalogEntry, agent: AgentRecord?) async throws -> JSONValue {
        if case let .loaded(load) = entry.access { return try await load() }
        return try Self.read(entry, agent: agent)
    }

    private static func read(_ entry: SettingsCatalogEntry, agent: AgentRecord?) throws -> JSONValue {
        switch entry.access {
        case let .main(read, _): return read()
        case let .workspace(read, _): return read()
        case let .agent(read, _):
            guard let agent else { throw SettingsToolError("\(entry.id) needs the agent's name or ID.") }
            return read(agent.settings)
        case .loaded: throw SettingsToolError("\(entry.id) is read elsewhere.")
        }
    }

    private func currentValue(for change: Change) async -> JSONValue? {
        if let target = change.workspaceID, workspaceID() != target { return nil }
        if let agent = change.agent {
            guard let current = try? await agents().first(where: { $0.id == agent.id }) else { return nil }
            return try? Self.read(change.entry, agent: current)
        }
        return try? await read(change.entry, agent: nil)
    }

    func discard(threadID: String) {
        pending = pending.filter { $0.value.threadID != threadID }
    }

    private static func checkWorkspace(_ object: [String: JSONValue], entry: SettingsCatalogEntry, target: UUID?) throws {
        guard entry.scope == .workspace else { return }
        guard let target else { throw SettingsToolError("No Workspace is open in Dahlia.") }
        guard object["workspace"]?.stringValue.flatMap(UUID.init(uuidString:)) == target else {
            throw SettingsToolError("Use the workspace ID returned by settings_search for the open Workspace.")
        }
    }

    private static func modelSetting(_ entry: SettingsCatalogEntry) -> String {
        switch entry.kind {
        case let .effort(model), let .fallback(model, _): model
        default: entry.id
        }
    }

    private func write(_ group: [Change]) async throws {
        try Task.checkCancellation()
        guard let first = group.first else { return }
        if let target = first.workspaceID, workspaceID() != target { throw Conflict() }
        if let agent = first.agent {
            try await changeAgent(agent.id) { settings in
                try Task.checkCancellation()
                for change in group {
                    guard case let .agent(read, _) = change.entry.access, read(settings) == change.before else { throw Conflict() }
                }
                for change in group where change.before != change.after {
                    guard case let .agent(_, write?) = change.entry.access else { throw Conflict() }
                    write(&settings, change.after)
                }
            }
        } else if case let .workspace(_, write) = first.entry.access {
            guard group.count == 1, let target = first.workspaceID,
                  try await write(target, first.before, first.after) else { throw Conflict() }
        } else {
            // Check the entire dependent group before any synchronous main-actor writes.
            for change in group {
                guard case let .main(read, _) = change.entry.access, read() == change.before else { throw Conflict() }
            }
            for change in group where change.before != change.after {
                guard case let .main(_, write?) = change.entry.access else { throw Conflict() }
                try write(change.after)
            }
        }
    }

    private func validate(
        _ value: JSONValue, for entry: SettingsCatalogEntry, agent: AgentRecord?, changes: [JSONValue], agents: [AgentRecord], models: [AIModel]
    ) async throws {
        let id = entry.id
        // A model or effort left empty follows its default, where the setting has one.
        let allowsEmpty = entry.defaultValue?.isEmpty ?? true
        switch entry.kind {
        case .toggle:
            guard value.boolValue != nil else { throw SettingsToolError("\(id) takes true or false.") }
        case let .choice(options):
            guard let string = value.stringValue, options.contains(string) else {
                throw SettingsToolError("\(id) takes one of: \(options.map { $0.isEmpty ? "\"\"" : $0 }.joined(separator: ", ")).")
            }
        case let .number(options):
            guard let number = value.intValue, options.contains(number) else {
                throw SettingsToolError("\(id) takes one of: \(options.map(String.init).joined(separator: ", ")).")
            }
        case let .linkTarget(allowsInherit):
            _ = try SettingsCatalog.linkTarget(value, allowsInherit: allowsInherit)
        case let .model(images):
            let usable = models.filter { !$0.hidden && (!images || $0.supportsImages) }
            guard let string = value.stringValue,
                  PiRuntimeService.matchingModel(string, in: usable) != nil || (allowsEmpty && string.isEmpty) else {
                throw SettingsToolError("\(id) takes a model this Mac can use now: \(usable.map(\.model).joined(separator: ", ")).")
            }
        case let .effort(modelSetting):
            let requested = Self.requested(modelSetting, agent: agent, changes: changes, agents: agents)
            let options = await efforts(modelSetting: modelSetting, agent: agent, models: models, model: requested) ?? []
            guard let string = value.stringValue, options.contains(string) || (allowsEmpty && string.isEmpty) else {
                throw SettingsToolError("\(id) takes one of: \(options.joined(separator: ", ")).")
            }
        case let .fallback(modelSetting, images):
            let usable = models.filter { !$0.hidden && (!images || $0.supportsImages) }
            guard let string = value.stringValue else { throw SettingsToolError("\(id) takes a model ID or \"\".") }
            guard !string.isEmpty else { return }
            guard let match = PiRuntimeService.matchingModel(string, in: usable) else {
                throw SettingsToolError("\(id) takes \"\" or a model this Mac can use now: \(usable.map(\.model).joined(separator: ", ")).")
            }
            var primary = Self.requested(modelSetting, agent: agent, changes: changes, agents: agents)
            if primary == nil, let setting = self.entry(modelSetting) { primary = try await read(setting, agent: agent).stringValue }
            guard Self.modelID(primary ?? "", images: images, models: models) != match.model else {
                throw SettingsToolError("\(id) must differ from \(modelSetting); use \"\" for none.")
            }
        case .summary:
            throw SettingsToolError("\(id) cannot be changed here.")
        }
    }

    private static func modelID(_ saved: String, images: Bool, models: [AIModel]) -> String {
        let requested = images && saved.isEmpty ? ScreenshotAnalysisService.defaultModel(in: models) : saved
        return PiRuntimeService.matchingModel(requested, in: images ? models.filter(\.supportsImages) : models)?.model ?? requested
    }

    /// The value the same request gives `setting` for this target, if it names it.
    private static func requested(_ setting: String, agent: AgentRecord?, changes: [JSONValue], agents: [AgentRecord]) -> String? {
        changes.first {
            guard $0.objectValue?["id"]?.stringValue == setting else { return false }
            if let agent { return $0.objectValue?["agent"]?.stringValue.flatMap { Self.agent($0, in: agents) }?.id == agent.id }
            return true
        }?.objectValue?["value"]?.stringValue
    }

    private func efforts(modelSetting: String, agent: AgentRecord?, models: [AIModel], model: String? = nil) async -> [String]? {
        guard let setting = self.entry(modelSetting) else { return nil }
        var modelID = model
        if modelID == nil { modelID = await (try? read(setting, agent: agent))?.stringValue }
        guard let modelID, let match = PiRuntimeService.matchingModel(modelID, in: models) else { return nil }
        return match.supportedReasoningEfforts.isEmpty ? [match.defaultReasoningEffort] : match.supportedReasoningEfforts.map(\.reasoningEffort)
    }

    // MARK: Presentation

    private static func listsModels(_ entry: SettingsCatalogEntry) -> Bool {
        switch entry.kind {
        case .model, .effort, .fallback: true
        default: false
        }
    }

    private static func describe(_ entry: SettingsCatalogEntry, models: [AIModel]) -> [String: JSONValue] {
        var result: [String: JSONValue] = [
            "id": .string(entry.id), "scope": .string(entry.scope.rawValue), "name": .string(entry.name),
            "label": .string(entry.title()), "description": .string(entry.detail), "location": .string(entry.location),
            "changeable": .bool(entry.isChangeable), "applies": .string(entry.applies),
        ]
        if let defaultValue = entry.defaultValue { result["default"] = .string(defaultValue) }
        if let rule = entry.rule { result["why_not"] = .string(rule.explanation) }
        switch entry.kind {
        case .toggle: result["type"] = .string("boolean")
        case let .choice(options): result["options"] = .array(options.map(JSONValue.string))
        case let .number(options): result["options"] = .array(options.map { .number(Double($0)) })
        case let .linkTarget(allowsInherit):
            result["options"] = .array(((allowsInherit ? ["inherit"] : []) + ["system", "application:<bundle ID>"]).map(JSONValue.string))
        case let .model(images), let .fallback(_, images):
            result["type"] = .string("model ID")
            result["options"] = .array(models.filter { !$0.hidden && (!images || $0.supportsImages) }.map { .string($0.model) })
        case .effort: result["type"] = .string("reasoning effort of the selected model")
        case .summary: break
        }
        return result
    }

    private static func agent(_ name: String, in agents: [AgentRecord]) -> AgentRecord? {
        if let exact = agents.first(where: { $0.id == name }) { return exact }
        let matches = agents.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return matches.count == 1 ? matches.first : nil
    }

    private static func refusal(_ entry: SettingsCatalogEntry) -> JSONValue {
        .object([
            "error": .string("\(entry.id) is not one you may change."),
            "id": .string(entry.id),
            "why_not": .string(entry.rule?.explanation ?? "It cannot be changed here."),
            "location": .string(entry.location),
            "next": .string("Tell the user why and offer settings_open."),
        ])
    }

    private static func line(_ change: Change) -> String {
        let target = change.agent.map { "\($0.name) · " } ?? change.workspaceID.map { "Workspace \($0.uuidString) · " } ?? ""
        return "\(target)\(change.entry.title()): \(change.before.displayText) → \(change.after.displayText)"
    }

    private static func json(_ change: Change) -> JSONValue {
        var object: [String: JSONValue] = ["id": .string(change.entry.id), "before": change.before, "after": change.after]
        if let agent = change.agent { object["agent"] = .string(agent.id) }
        if let workspace = change.workspaceID { object["workspace"] = .string(workspace.uuidString) }
        return .object(object)
    }
}
