import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation

/// Keeps start and end in order without making capture or finalization wait on the inbox.
@MainActor
final class AgentMeetingEvents {
    private(set) var pending: Task<Void, Never>?

    func started(_ service: MeetingPersistenceService, dbQueue: any WriteDatabase) {
        let inbox = AgentInboxService(dbQueue: dbQueue)
        enqueue(service.recordingSession, in: inbox)
        service.onRecordingSaved = { [weak self] session in self?.enqueue(session, in: inbox) }
    }

    private func enqueue(_ session: RecordingSessionRecord, in inbox: AgentInboxService) {
        pending = Task { [pending, now = Date.now] in
            await pending?.value
            do {
                try await inbox.recordMeetingEvent(session, now: now)
            } catch {
                FeatureErrorReporter.capture(error, context: ["source": "agentMeetingEvent"])
            }
        }
    }
}
