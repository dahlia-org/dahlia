import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation

package struct AgentTimerPreset: Equatable, Sendable {
    package let name: String
    package let schedule: String
    package let note: String
    package var enabled = true

    package init(name: String, schedule: String, note: String) {
        self.name = name
        self.schedule = schedule
        self.note = note
    }

    func timer(agentID: String, now: Date) throws -> AgentTimerRecord {
        let note = try AgentInboxService.timerNote(note)
        return try AgentTimerRecord(
            id: UUID.v7().uuidString, agentID: agentID, name: AgentInboxService.timerName(name.nilIfBlank ?? note),
            schedule: AgentInboxService.timerSchedule(schedule), note: note, enabled: enabled,
            lastFiredAt: now, lastFireDate: nil, createdAt: now, updatedAt: now
        )
    }
}
