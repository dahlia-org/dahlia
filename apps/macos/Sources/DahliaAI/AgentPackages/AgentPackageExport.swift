import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    /// Snapshot only definition files. Work, memory, credentials and execution history are never inventoried.
    func exportAgentPackage(_ id: String) throws -> AgentPackage {
        let agent = try agent(id)
        let home = try URL(filePath: CanonicalPath.realPath(botHome(agent)))
        let settings = agent.settings
        let skills = try agentSkillDirectories(agent, home: home)
        var definition = settings.definition ?? AgentDefinition(
            id: "agent-" + UUID().uuidString.lowercased(), name: agent.name, avatar: agent.avatar, color: agent.color
        )
        definition.name = agent.name
        definition.avatar = agent.avatar
        definition.color = agent.color
        definition.requiresWorkspace = settings.workspaceScope?.workspaceID != nil
        definition.workerDeniedTools = settings.workerDeniedTools
        definition.skills = skills.map(\.lastPathComponent)
        let sources = try history().agents.inbox(id).sources()
        // Portable roles survive independently of this Mac's bindings and source rows.
        let originalSources = definition.sources
        definition.sources = []
        let retired = Set(settings.retiredPackageSourceIDs)
        for source in sources where source.kind != "mcp" || !retired.contains(source.id) {
            let original = originalSources.first { settings.packageSourceIDs[$0.id] == source.id }
            let key = original?.id ?? "source-" + UUID().uuidString.lowercased()
            let connector = source.kind == "mcp" ? original?.connector ?? key : nil
            if let connector, !definition.connectors.contains(where: { $0.id == connector }) {
                definition.connectors.append(.init(
                    id: connector, name: source.name, kind: .mcp, required: true,
                    purpose: .init(en: L10n.agentAlwaysOnSources)
                ))
            }
            definition.sources.append(.init(
                id: key, name: source.name, kind: source.kind, connector: connector,
                instructions: source.instructions, intervalMinutes: source.intervalMinutes,
                leadHours: source.leadHours, dailyAt: source.dailyAt, service: source.service, options: source.sourceOptions
            ))
        }
        // Unbound suggestions have no source row yet and still need to survive an export.
        for source in originalSources where source.kind == "mcp" {
            guard let connector = source.connector, settings.connectorBindings[connector] == nil else { continue }
            if !definition.sources.contains(where: { $0.id == source.id }) { definition.sources.append(source) }
        }
        definition.schedules = try history().agents.inbox(id).timers().enumerated().map { index, timer in
            .init(id: "schedule-\(index)", name: .init(en: timer.name), schedule: timer.schedule, prompt: .init(en: timer.note))
        }
        definition.views = try agentViews(id).enumerated().map { index, view in
            .init(
                id: "view-\(index)",
                name: .init(en: view.name),
                kind: view.kind.rawValue,
                path: view.path,
                command: view.command,
                preview: view.preview
            )
        }
        var files = try ["SOUL.md": AgentViews.read(home.appending(path: "SOUL.md"), limit: 4_194_304)]
        for folder in skills {
            try AgentPackage.collect(folder, root: home, into: &files, skills: definition.skills, exporting: true)
        }
        for view in definition.views where view.kind != "work" {
            let path = "views/" + view.path
            if view.kind == "app" {
                try AgentPackage.collect(home.appending(path: path), root: home, into: &files, skills: definition.skills, exporting: true)
            } else {
                files[path] = try AgentViews.read(home.appending(path: path), limit: 4_194_304)
            }
        }
        try AgentPackage.collectOwnedViewFiles(settings.packageViewFiles, home: home, into: &files)
        let result = AgentPackage(definition: definition, files: files)
        try result.validate()
        return result
    }
}
