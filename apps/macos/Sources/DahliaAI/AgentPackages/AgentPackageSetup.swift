import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentOrchestrator {
    func configuredSources(_ definition: AgentDefinition, bindings: [String: String], enabled: Bool) throws -> [AgentSourcePreset] {
        let settings = mcpSettings()
        return try definition.automation.sources.compactMap { entry in
            var source = AgentPackage.sourceRecord(entry)
            if entry.kind == "mcp" {
                guard let key = entry.connector, let connection = bindings[key] else { return nil }
                guard let server = settings.serverName(for: connection) else { throw AgentPackage.invalid }
                source.server = server
                source.connectionID = connection
            }
            source.enabled = enabled
            return .configured(source)
        }
    }
}

package extension ChatSessionEngine {
    /// Role bindings explain which existing service to use; they never add servers or authorize tools.
    func packageConnectionContext(_ agent: AgentRecord, settings: AgentMCPSettings) throws -> String? {
        guard let definition = agent.settings.definition else { return nil }
        let connections: [JSONValue] = definition.connectors.map { connector in
            let server = agent.settings.connectorBindings[connector.id].flatMap { settings.serverName(for: $0) }
            return .object([
                "key": .string(connector.id), "name": .string(connector.name), "kind": .string(connector.kind.rawValue),
                "required": .bool(connector.required), "purpose": .string(connector.purpose.localized),
                "registered_server": server.map(JSONValue.string) ?? .null,
            ])
        }
        let context: [String: JSONValue] = [
            "expected_connections": .array(connections),
            "allowed_tools": definition.tools.allowed.map { .array($0.map(JSONValue.string)) } ?? .null,
            "disallowed_tools": .array(definition.tools.denied.map(JSONValue.string)),
            "worker_denied_tools": .array(agent.settings.workerDeniedTools.map(JSONValue.string)),
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try String(decoding: encoder.encode(context), as: UTF8.self)
    }

    internal func packageConnectionContext(threadID: String) throws -> String? {
        let agents = try history().agents
        return try (agents.agent(ofThread: threadID) ?? agents.workerAgent(threadID)).flatMap {
            try packageConnectionContext($0, settings: mcpSettings())
        }
    }

    func bundledAgentPackages() throws -> [AgentPackage] { try AgentPackage.bundled() }

    func writeAgentPackage(_ package: AgentPackage, to url: URL, replacingExisting: Bool = false) throws {
        try package.write(to: url, replacingExisting: replacingExisting)
    }

    func readAgentPackage(_ url: URL) throws -> AgentPackage { try AgentPackage.read(url) }

    /// Existing profiles keep their guidance and jobs; only the missing dedicated skill is seeded once.
    func agentSkillDirectories(_ agent: AgentRecord, home selectedHome: URL) throws -> [URL] {
        let home = URL(filePath: CanonicalPath.realPath(selectedHome))
        let names: [String]
        if let definition = agent.settings.definition {
            names = definition.skills
        } else if agent.settings.workspaceScope?.analyzesAccounts == true {
            names = ["account-analysis"]
            let destination = home.appending(path: "skills/account-analysis")
            if !FileManager.default.fileExists(atPath: destination.path) {
                let source = try PiBundle.analysisSkill(resources: runtime.resources)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: source, to: destination)
            }
        } else { names = [] }
        return try names.map { name in
            guard AgentPackage.key(name) else { throw AgentPackage.invalid }
            let folder = home.appending(path: "skills/\(name)")
            _ = try AgentViews.read(folder.appending(path: "SKILL.md"), limit: 4_194_304)
            return folder
        }
    }
}
