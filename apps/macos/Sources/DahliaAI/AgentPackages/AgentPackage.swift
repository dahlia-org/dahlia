import DahliaDomain
import DahliaFoundation
import Foundation

/// A portable definition and its files, shared by directory and tar.gz packages.
package struct AgentPackage: Equatable, Sendable {
    package var definition: AgentDefinition
    package var files: [String: Data]

    package init(definition: AgentDefinition, files: [String: Data]) {
        self.definition = definition
        self.files = files
    }

    package var soul: String { String(decoding: files["SOUL.md"] ?? Data(), as: UTF8.self) }
    static var invalid: AgentInboxService.Failure { .init(message: L10n.agentPackageInvalid) }

    package func validate() throws {
        guard try encodedDefinition().count <= 262_144 else { throw Self.invalid }
        guard definition.schemaVersion == 2, Self.key(definition.id), !definition.version.isEmpty, definition.version.count <= 80,
              !definition.identity.name.isEmpty, definition.identity.name.count <= 80, files["SOUL.md"] != nil,
              definition.skills.count <= 64, Set(definition.skills).count == definition.skills.count, definition.skills.allSatisfy(Self.key),
              definition.automation.sources.count <= 32, definition.automation.schedules.count <= 32, definition.views.count <= 32,
              definition.connectors.count <= 32,
              files.count <= 256, files.values.allSatisfy({ $0.count <= 4_194_304 }),
              files.values.reduce(0, { $0 + $1.count }) <= 16_777_216,
              [definition.automation.sources.map(\.id), definition.automation.schedules.map(\.id), definition.connectors.map(\.id)]
              .allSatisfy({ Set($0).count == $0.count && $0.allSatisfy(Self.key) }) else { throw Self.invalid }
        for patterns in [definition.tools.allowed ?? [], definition.tools.denied, definition.tools.workers.denied] {
            guard patterns.count <= 256, patterns.allSatisfy({
                !$0.isEmpty && $0.utf8.count <= 256 && !$0.unicodeScalars
                    .contains(where: { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) })
            }) else { throw Self.invalid }
        }
        try validateFiles()
        try validateAutomation()
        try validateViews()
    }

    private func validateFiles() throws {
        for (path, data) in files {
            guard Self.allowed(path, skills: definition.skills),
                  !path.hasSuffix(".md") || String(data: data, encoding: .utf8) != nil else { throw Self.invalid }
        }
        for name in definition.skills {
            let prefix = "skills/\(name)/"
            let skillFiles = Dictionary(uniqueKeysWithValues: files.compactMap { path, data in
                path.hasPrefix(prefix) ? (String(path.dropFirst(prefix.count)), data) : nil
            })
            guard skillFiles["SKILL.md"] != nil else { throw Self.invalid }
            try AgentSkillService.validate(skillFiles, name: name, validateContent: { _ in })
        }
    }

    private func validateAutomation() throws {
        for source in definition.automation.sources {
            guard ["meeting", "calendar", "mcp"].contains(source.kind) else { throw Self.invalid }
            var record = Self.sourceRecord(source)
            if source.kind == "mcp" {
                guard let connector = source.connector,
                      definition.connectors.contains(where: { $0.id == connector && $0.kind == .mcp }) else { throw Self.invalid }
                record.server = "pending"
                record.connectionID = "pending"
            } else {
                guard source.connector == nil else { throw Self.invalid }
            }
            try AgentInboxService.validateSource(record)
        }
        for schedule in definition.automation.schedules {
            _ = try AgentInboxService.timerName(schedule.name.en)
            if let ja = schedule.name.ja { _ = try AgentInboxService.timerName(ja) }
            _ = try AgentInboxService.timerSchedule(schedule.schedule)
            _ = try AgentInboxService.timerNote(schedule.prompt.en)
            if let ja = schedule.prompt.ja { _ = try AgentInboxService.timerNote(ja) }
        }
    }

    private func validateViews() throws {
        let views = try viewDefinitions()
        try AgentViews.check(views)
        for view in views where !view.path.hasPrefix("work/") {
            if !view.isApp, files[view.path] == nil { throw Self.invalid }
            if view.isApp, !files.keys.contains(where: { $0.hasPrefix(view.path + "/") }) { throw Self.invalid }
        }
    }

    static func key(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 100 && value.unicodeScalars
            .allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_").contains($0) }
    }

    static func allowed(_ path: String, skills: [String]) -> Bool {
        guard AgentViews.valid(path), path.components(separatedBy: "/").count <= 16,
              !isMetadata(path), !path.components(separatedBy: "/").contains("node_modules") else { return false }
        return path == "SOUL.md" || path.hasPrefix("views/") || skills.contains { path.hasPrefix("skills/\($0)/") }
    }

    func viewDefinitions() throws -> [AgentViewDefinition] {
        try definition.views.map(AgentViewDefinition.init)
    }

    package static func sourceRecord(_ source: AgentDefinition.Source) -> AgentSourceRecord {
        var record = AgentSourceRecord(
            id: UUID.v7().uuidString, agentID: "", name: source.name, server: "", instructions: source.instructions,
            intervalMinutes: source.intervalMinutes, allowedSenders: "[]", enabled: false, createdAt: .now, updatedAt: .now,
            kind: source.kind, dailyAt: source.dailyAt, leadHours: source.leadHours, service: source.service
        )
        record.sourceOptions = source.options
        return record
    }
}
