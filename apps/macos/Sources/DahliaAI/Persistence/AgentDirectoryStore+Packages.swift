import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

extension AgentDirectoryStore {
    func bindPackageConnector(_ id: String, key: String, connection: String?, server: String?, expected: String?) throws {
        try database.write { db in
            guard var agent = try AgentRecord.fetchOne(db, key: id), let definition = agent.settings.definition,
                  definition.connectors.contains(where: { $0.id == key && $0.kind == .mcp }),
                  agent.settings.connectorBindings[key] == expected else { throw AgentPackage.invalid }
            for entry in definition.sources where entry.kind == "mcp" && entry.connector == key {
                var current: AgentSourceRecord?
                if let previous = agent.settings.packageSourceIDs[entry.id] {
                    current = try AgentSourceRecord.fetchOne(db, key: previous)
                    guard current == nil || current?.agentID == id else { throw AgentPackage.invalid }
                    try db.execute(
                        sql: "UPDATE agent_event_sources SET enabled=0, revision=revision+1 WHERE id=? AND agentID=?",
                        arguments: [previous, id]
                    )
                }
                if let connection, let server {
                    var source = AgentPackage.sourceRecord(entry)
                    if let current {
                        agent.settings.retiredPackageSourceIDs.append(current.id)
                        source.allowedSenders = current.allowedSenders
                        source.name = current.name
                        source.instructions = current.instructions
                        source.intervalMinutes = current.intervalMinutes
                        source.dailyAt = current.dailyAt
                        source.leadHours = current.leadHours
                        source.service = current.service
                        source.options = current.options
                    }
                    source.agentID = id
                    source.server = server
                    source.connectionID = connection
                    try AgentInboxService.validateSource(source)
                    try source.insert(db)
                    agent.settings.packageSourceIDs[entry.id] = source.id
                }
            }
            agent.settings.connectorBindings[key] = connection
            agent.updatedAt = .now
            try agent.update(db, columns: ["settingsJSON", "updatedAt"])
        }
    }
}

package extension AgentOrchestrator {
    func bindPackageConnector(_ id: String, key: String, connection: String?, expected: String?) throws {
        let server = connection.flatMap { mcpSettings().serverName(for: $0) }
        guard connection == nil || server != nil else { throw AgentPackage.invalid }
        try agentStore().bindPackageConnector(id, key: key, connection: connection, server: server, expected: expected)
    }
}
