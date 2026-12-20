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
        package init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self.init(id: name, name: name, kind: .mcp, required: true, purpose: .init(en: name))
                return
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let id = try values.decode(String.self, forKey: .id)
            let name = try values.decodeIfPresent(String.self, forKey: .name) ?? id
            try self.init(
                id: id, name: name, kind: values.decodeIfPresent(Kind.self, forKey: .kind) ?? .mcp,
                required: values.decodeIfPresent(Bool.self, forKey: .required) ?? true,
                purpose: values.decodeIfPresent(Text.self, forKey: .purpose) ?? .init(en: name)
            )
        }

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

    }

    package struct Identity: Codable, Equatable, Sendable {
        package var name: String
        package var summary: Text
        package var avatar: String
        package var color: String
    }

    package struct Tools: Codable, Equatable, Sendable {
        package struct Workers: Codable, Equatable, Sendable {
            package var denied: [String] = []
        }

        package var allowed: [String]?
        package var denied: [String] = []
        package var workers = Workers()
    }

    package struct Automation: Codable, Equatable, Sendable {
        package var sources: [Source] = []
        package var schedules: [Schedule] = []
    }

    package var schemaVersion = 2
    package var id: String
    package var version = "1.0.0"
    package var identity: Identity
    package var connectors: [Connector] = []
    package var tools = Tools()
    package var skills: [String] = []
    package var automation = Automation()
    package var views: [View] = []

    package init(id: String, name: String, avatar: String, color: String) {
        self.id = id
        identity = Identity(name: name, summary: .init(en: name), avatar: avatar, color: color)
    }

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try values.decode(Int.self, forKey: .schemaVersion)
        guard schema == 2 else {
            throw DecodingError.dataCorruptedError(forKey: .schemaVersion, in: values, debugDescription: "Unsupported agent schema")
        }
        id = try values.decode(String.self, forKey: .id)
        version = try values.decode(String.self, forKey: .version)
        connectors = try values.decode([Connector].self, forKey: .connectors)
        skills = try values.decode([String].self, forKey: .skills)
        views = try values.decode([View].self, forKey: .views)
        identity = try values.decode(Identity.self, forKey: .identity)
        tools = try values.decode(Tools.self, forKey: .tools)
        automation = try values.decode(Automation.self, forKey: .automation)
    }
}
