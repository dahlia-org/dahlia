import Foundation

/// Portable instructions and setup suggestions. Connection bindings and execution permissions stay local.
package struct AgentDefinition: Codable, Equatable, Sendable, Identifiable {
    package struct Text: Codable, Equatable, Sendable {
        package var en: String
        package var ja: String?
        package init(en: String, ja: String? = nil) { self.en = en
            self.ja = ja
        }

        package var localized: String { Locale.current.language.languageCode?.identifier == "ja" ? ja ?? en : en }
    }

    package struct Connector: Codable, Equatable, Sendable, Identifiable {
        package enum Kind: String, Codable, Sendable { case meetings, calendar, mcp, webSearch }
        package var id: String
        package var name: String
        package var kind: Kind
        package var required: Bool
        package var purpose: Text
        package init(id: String, name: String, kind: Kind, required: Bool, purpose: Text) {
            self.id = id
            self.name = name
            self.kind = kind
            self.required = required
            self.purpose = purpose
        }
    }

    package struct Source: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var name: String
        package var kind: String
        package var connector: String?
        package var instructions: String
        package var intervalMinutes: Int
        package var leadHours: Double?
        package var dailyAt: String?
        package var service: String
        package var options: AgentSourceOptions
        package init(
            id: String,
            name: String,
            kind: String,
            connector: String? = nil,
            instructions: String,
            intervalMinutes: Int,
            leadHours: Double? = nil,
            dailyAt: String? = nil,
            service: String = "",
            options: AgentSourceOptions
        ) {
            self.id = id
            self.name = name
            self.kind = kind
            self.connector = connector
            self.instructions = instructions
            self.intervalMinutes = intervalMinutes
            self.leadHours = leadHours
            self.dailyAt = dailyAt
            self.service = service
            self.options = options
        }
    }

    package struct Schedule: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var name: Text
        package var schedule: String
        package var prompt: Text
        package init(id: String, name: Text, schedule: String, prompt: Text) {
            self.id = id
            self.name = name
            self.schedule = schedule
            self.prompt = prompt
        }
    }

    package struct View: Codable, Equatable, Sendable, Identifiable {
        package var id: String { path }
        package var name: Text
        package var path: String
        package var command: String?
        package var preview: String?
        package init(name: Text, path: String, command: String? = nil, preview: String? = nil) {
            self.name = name
            self.path = path
            self.command = command
            self.preview = preview
        }

        private enum CodingKeys: String, CodingKey { case name, path, command, preview }
        private enum LegacyKeys: String, CodingKey { case kind }

        package init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            name = try values.decode(Text.self, forKey: .name)
            let legacy = try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(String.self, forKey: .kind)
            let rawPath = try values.decode(String.self, forKey: .path)
            switch legacy {
            case nil: path = rawPath
            case "work": path = "work/" + rawPath
            case "html", "app": path = "views/" + rawPath
            default: throw DecodingError.dataCorruptedError(forKey: .path, in: values, debugDescription: "Unknown legacy view kind")
            }
            command = try values.decodeIfPresent(String.self, forKey: .command)
            preview = try values.decodeIfPresent(String.self, forKey: .preview)
            if let legacy, legacy != "app" { command = nil
                preview = nil
            }
            if legacy == "app", command?.nilIfBlank == nil {
                throw DecodingError.dataCorruptedError(forKey: .command, in: values, debugDescription: "An app requires a command")
            }
        }
    }

    package var schemaVersion: Int
    package var id: String
    package var version: String
    package var name: String
    package var summary: Text
    package var avatar: String
    package var color: String
    package var requiresWorkspace: Bool
    package var skills: [String]
    package var workerDeniedTools: [String]
    package var connectors: [Connector]
    package var sources: [Source]
    package var schedules: [Schedule]
    package var views: [View]
    package init(id: String, name: String, avatar: String, color: String) {
        schemaVersion = 1
        self.id = id
        version = "1.0.0"
        self.name = name
        summary = .init(en: name)
        self.avatar = avatar
        self.color = color
        requiresWorkspace = false
        skills = []
        workerDeniedTools = []
        connectors = []
        sources = []
        schedules = []
        views = []
    }
}
