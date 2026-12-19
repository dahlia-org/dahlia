import DahliaAI
import DahliaFoundation
import Foundation

/// The gallery and imported definitions share exactly the same package format.
package struct AgentTemplate: Identifiable, Sendable, Equatable {
    package let package: AgentPackage
    package var id: String { package.definition.id }
    package var name: String { package.definition.name }
    package var avatar: String { package.definition.avatar }
    package var color: String { package.definition.color }
    package var soul: String { package.soul }
    package var summary: String { package.definition.summary.localized }
    package var workerDeniedTools: [String] { package.definition.workerDeniedTools }
    package var requiresWorkspace: Bool { package.definition.requiresWorkspace }
    package var sources: [AgentSourcePreset] { package.definition.sources.map { entry in
        var source = AgentPackage.sourceRecord(entry)
        source.enabled = true
        return .configured(source)
    } }
    package var timer: AgentTimerPreset? { timers.first }
    package var timers: [AgentTimerPreset] {
        package.definition.schedules.map { .init(name: $0.name.localized, schedule: $0.schedule, note: $0.prompt.localized) }
    }

    package var sourceSummary: String { package.definition.sources.map(\.name).joined(separator: "\n") }
    package static let all: [Self] = (try? AgentPackage.bundled().map { Self(package: $0) }) ?? []
    package static var supervisor: Self { builtin("supervisor") }
    package static var meetingPrep: Self { builtin("meeting-prep") }
    package static var meetingFollowUp: Self { builtin("meeting-follow-up") }
    package static var actionItemTracker: Self { builtin("action-item-tracker") }
    package static var accountAnalyst: Self { builtin("account-analyst") }
    private static func builtin(_ id: String) -> Self {
        guard let template = all.first(where: { $0.id == id }) else { preconditionFailure("Missing agent definition: \(id)") }
        return template
    }
}
