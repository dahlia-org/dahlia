import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

/// The skill is the list identity, including archived or unavailable skills that still have change history.
package struct AgentSkillSettingsEntry: Identifiable, Sendable {
    package let name: String
    package let skill: ChatSlashCommand?
    package let provenance: SkillProvenance
    package var id: String { name }
    package var isReadOnly: Bool { provenance != .account }

    @concurrent
    package static func grouped(
        skills: [ChatSlashCommand],
        changes: [AgentLearningChangeRecord],
        root: URL,
        resolvePath: @Sendable (URL) -> String = PiSandbox.realPath
    ) async throws -> [Self] {
        try Task.checkCancellation()
        let catalog = Dictionary(skills.map { ($0.displayName, $0) }, uniquingKeysWith: { first, _ in first })
        let names = Set(catalog.keys).union(changes.lazy.filter { $0.kind == "skill" }.map(\.target))
        return try names.sorted().map { name in
            try Task.checkCancellation()
            let skill = catalog[name]
            let file = skill?.skillFileURL.map { URL(filePath: resolvePath($0)) }
            return Self(
                name: name,
                skill: skill,
                provenance: .of(name: name, file: file, root: root, presetSkillNames: Set(PiBundle.presetSkillNames))
            )
        }
    }

    package init(name: String, skill: ChatSlashCommand? = nil, provenance: SkillProvenance) {
        self.name = name
        self.skill = skill
        self.provenance = provenance
    }
}
