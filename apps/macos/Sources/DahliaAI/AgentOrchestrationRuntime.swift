import DahliaDomain
import DahliaFoundation
import Foundation

/// Application capabilities; orchestration owns no credentials or resource-bundle lookup.
package protocol AgentOrchestrationRuntime: Sendable {
    var isConfigured: Bool { get }
    var recordingActivity: any RecordingActivityObserving { get }
    func requireConfigured() async throws
    func connect(_ request: AgentLearningLaunch, bridge: @escaping PiRPCConnection.Bridge) async throws -> PiRPCConnection
    func intakeSkillURL() -> URL?
    func prepareIntakeMCP(agentURL: URL) throws
    func databricksWorkspaces() -> [URL]
    func isValidAgentAvatar(avatar: String, color: String) -> Bool
    func reportAgentError(_ error: any Error, source: String)
}

/// The chat engine retains the turn and subscription; the orchestrator decides when durable intake has completed.
package protocol AgentChatRuntime: AnyObject, Sendable {
    func cancelIntakeOpening(_ threadID: String) async
    func closeBotRuns(stop: Bool) async
    func currentCalendarSnapshot() async -> AgentCalendarSnapshot
    func closeSession(_ threadID: String) async
    func publishStates() async
    func scheduleRuns(accountID: String) async
    func retireBotThread(_ threadID: String) async
    func setAgentHomeDeleting(_ agentID: String, deleting: Bool) async
    func performIntake(
        _ run: ChatRunRecord,
        inputs: [AgentInput],
        effort: String,
        completed: @escaping @Sendable (UUID) async throws -> Bool
    ) async throws
}
