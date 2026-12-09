import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

extension SettingsToolService {
    func entry(_ id: String) -> SettingsCatalogDomain? {
        catalog.first { $0.id == id }
    }

    func read(_ entry: SettingsCatalogDomain, agent: AgentRecord?) async throws -> JSONValue {
        if case let .loaded(load) = entry.access { return try await load() }
        return try Self.read(entry, agent: agent)
    }

    static func read(_ entry: SettingsCatalogDomain, agent: AgentRecord?) throws -> JSONValue {
        switch entry.access {
        case let .main(read, _): return read()
        case let .workspace(read, _): return read()
        case let .agent(read, _):
            guard let agent else { throw SettingsToolError("\(entry.id) needs the agent's name or ID.") }
            return read(agent.settings)
        case .loaded: throw SettingsToolError("\(entry.id) is read elsewhere.")
        }
    }

    func currentValue(for change: Change) async -> JSONValue? {
        if let target = change.workspaceID, workspaceID() != target { return nil }
        if let agent = change.agent {
            guard let current = try? await agents().first(where: { $0.id == agent.id }) else { return nil }
            return try? Self.read(change.entry, agent: current)
        }
        return try? await read(change.entry, agent: nil)
    }

    package func discard(threadID: String) {
        pending = pending.filter { $0.value.threadID != threadID }
    }

    static func checkWorkspace(_ object: [String: JSONValue], entry: SettingsCatalogDomain, target: UUID?) throws {
        guard entry.scope == .workspace else { return }
        guard let target else { throw SettingsToolError("No Workspace is open in Dahlia.") }
        guard object["workspace"]?.stringValue.flatMap(UUID.init(uuidString:)) == target else {
            throw SettingsToolError("Use the workspace ID returned by settings_search for the open Workspace.")
        }
    }

    static func modelSetting(_ entry: SettingsCatalogDomain) -> String {
        switch entry.kind {
        case let .effort(model), let .fallback(model, _): model
        default: entry.id
        }
    }

    func write(_ group: [Change]) async throws {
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
            try writeMainChanges(group)
        }
    }

    func validate(
        _ value: JSONValue, for entry: SettingsCatalogDomain, agent: AgentRecord?, changes: [JSONValue], agents: [AgentRecord], models: [AIModel]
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
                  PiRuntimeService.matchingModel(string, in: usable, directory: directory) != nil || (allowsEmpty && string.isEmpty) else {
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
            guard let match = PiRuntimeService.matchingModel(string, in: usable, directory: directory) else {
                throw SettingsToolError("\(id) takes \"\" or a model this Mac can use now: \(usable.map(\.model).joined(separator: ", ")).")
            }
            var primary = Self.requested(modelSetting, agent: agent, changes: changes, agents: agents)
            if primary == nil, let setting = self.entry(modelSetting) { primary = try await read(setting, agent: agent).stringValue }
            guard modelID(primary ?? "", images: images, models: models) != match.model else {
                throw SettingsToolError("\(id) must differ from \(modelSetting); use \"\" for none.")
            }
        case .summary:
            throw SettingsToolError("\(id) cannot be changed here.")
        }
    }

    func modelID(_ saved: String, images: Bool, models: [AIModel]) -> String {
        let requested = images && saved.isEmpty ? ScreenshotAnalysisService.defaultModel(in: models, directory: directory) : saved
        return PiRuntimeService.matchingModel(requested, in: images ? models.filter(\.supportsImages) : models, directory: directory)?
            .model ?? requested
    }

    /// The value the same request gives `setting` for this target, if it names it.
    static func requested(_ setting: String, agent: AgentRecord?, changes: [JSONValue], agents: [AgentRecord]) -> String? {
        changes.first {
            guard $0.objectValue?["id"]?.stringValue == setting else { return false }
            if let agent { return $0.objectValue?["agent"]?.stringValue.flatMap { Self.agent($0, in: agents) }?.id == agent.id }
            return true
        }?.objectValue?["value"]?.stringValue
    }

    func efforts(modelSetting: String, agent: AgentRecord?, models: [AIModel], model: String? = nil) async -> [String]? {
        guard let setting = self.entry(modelSetting) else { return nil }
        var modelID = model
        if modelID == nil { modelID = await (try? read(setting, agent: agent))?.stringValue }
        guard let modelID, let match = PiRuntimeService.matchingModel(modelID, in: models, directory: directory) else { return nil }
        return match.supportedReasoningEfforts.isEmpty ? [match.defaultReasoningEffort] : match.supportedReasoningEfforts.map(\.reasoningEffort)
    }

    // MARK: Presentation

    static func listsModels(_ entry: SettingsCatalogDomain) -> Bool {
        switch entry.kind {
        case .model, .effort, .fallback: true
        default: false
        }
    }

    private func writeMainChanges(_ group: [Change]) throws {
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
