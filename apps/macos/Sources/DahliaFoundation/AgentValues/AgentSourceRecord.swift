import Foundation

/// Where the always-on agent reads: an MCP server, what to read there, how often, and how far it has read.
package struct AgentSourceRecord: Codable, Identifiable, Sendable {
    package var id: String
    package var agentID: String
    package var name: String
    package var server: String
    package var instructions: String
    package var intervalMinutes: Int
    package var allowedSenders: String
    package var cursor: String?
    package var enabled: Bool
    package var lastIntakeAt: Date?
    package var createdAt: Date
    package var updatedAt: Date
    package var revision = 1
    package var connectionID = ""
    package var kind = "mcp"
    package var lastReadCount = 0
    package var lastRecordedCount = 0
    package var dailyAt: String?
    package var leadHours: Double?
    /// `mail`, `slack`, or empty for another MCP server and the calendar. Fixed when the Source is created.
    package var service = ""
    /// `AgentSourceOptions` as JSON.
    package var options = "{}"

    package var sourceOptions: AgentSourceOptions {
        get { (try? JSONDecoder().decode(AgentSourceOptions.self, from: Data(options.utf8))) ?? .init() }
        set {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            options = String(decoding: (try? encoder.encode(newValue)) ?? Data("{}".utf8), as: UTF8.self)
        }
    }

    /// Reading channels the user has not joined needs channels or notes to say which, or it has no bound.
    package var lacksSlackChannels: Bool {
        service == "slack" && sourceOptions.slackScope == .all && (sourceOptions.includeChannels ?? []).isEmpty
            && instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package init(
        id: String,
        agentID: String,
        name: String,
        server: String,
        instructions: String,
        intervalMinutes: Int,
        allowedSenders: String,
        cursor: String? = nil,
        enabled: Bool,
        lastIntakeAt: Date? = nil,
        createdAt: Date,
        updatedAt: Date,
        revision: Int = 1,
        connectionID: String = "",
        kind: String = "mcp",
        lastReadCount: Int = 0,
        lastRecordedCount: Int = 0,
        dailyAt: String? = nil,
        leadHours: Double? = nil,
        service: String = "",
        options: String = "{}"
    ) {
        self.id = id
        self.agentID = agentID
        self.name = name
        self.server = server
        self.instructions = instructions
        self.intervalMinutes = intervalMinutes
        self.allowedSenders = allowedSenders
        self.cursor = cursor
        self.enabled = enabled
        self.lastIntakeAt = lastIntakeAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.revision = revision
        self.connectionID = connectionID
        self.kind = kind
        self.lastReadCount = lastReadCount
        self.lastRecordedCount = lastRecordedCount
        self.dailyAt = dailyAt
        self.leadHours = leadHours
        self.service = service
        self.options = options
    }

}
