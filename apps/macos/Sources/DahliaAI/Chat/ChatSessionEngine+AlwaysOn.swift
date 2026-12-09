import DahliaDomain
import DahliaFoundation
import Foundation

/// The agents' clock work: timers, routing, and reading one Source at a time, whichever agent owns it, with its own Pi
/// process. Intake sees only that Source's read-only MCP tools and `event_record`. Each intake is a turn of the Source's
/// intake thread that starts a new Pi session, as `/clear` and T3's `fresh_session` schedules do: the thread keeps every
/// run, and no run sees an earlier one. The agents' threads are in `ChatSessionEngine+DahliaBot`.
package extension ChatSessionEngine {
    /// Rechecked after asynchronous preparation, immediately before autonomous work is published.
    func validateBotActivity(source: AgentSourceRecord? = nil) throws {
        try Task.checkCancellation()
        let inbox = try inboxService()
        guard runtime.isConfigured, !runtime.recordingActivity.current.isActive,
              try !inbox.isPaused() else { throw CancellationError() }
        if let source {
            guard !source.connectionID.isEmpty,
                  mcpSettings().connectionID(for: source.server) == source.connectionID,
                  try inbox.source(source.id).map({ $0.enabled && $0.revision == source.revision }) == true
            else { throw CancellationError() }
        }
    }

    /// The procedure is the bundled intake skill; these limits stay whatever the skill says.
    nonisolated static var intakeSystemPrompt: String { AgentOrchestrator.intakeSystemPrompt }

    /// One agent's inbox; with none, only what names its rows by ID and the app's housekeeping.
    func inboxService(_ agentID: String = "") throws -> AgentInboxService {
        try history().inbox(agentID)
    }

    nonisolated static func intakeModelArguments(_ choice: (model: String, effort: String?)?) -> [String] {
        AgentOrchestrator.intakeModelArguments(choice)
    }

}
