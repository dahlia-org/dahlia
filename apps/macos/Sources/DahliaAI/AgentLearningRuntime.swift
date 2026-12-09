import DahliaDomain
import DahliaFoundation
import Foundation

/// Capabilities supplied by the app; learning never reaches native settings, resources or credentials directly.
package protocol AgentLearningRuntime: Sendable {
    var preferences: PreferencesAccess { get }
    var isConfigured: Bool { get }
    var recordingActivity: any RecordingActivityObserving { get }
    func requireConfigured() async throws
    func models(forceRefresh: Bool) async throws -> [AIModel]
    func skills() async throws -> [ChatSlashCommand]
    func connect(_ request: AgentLearningLaunch, bridge: @escaping PiRPCConnection.Bridge) async throws -> PiRPCConnection
    func close(_ connection: PiRPCConnection) async
    func prepareReviewModel(account: String, kind: AgentLearningSettings.ReviewKind, models: [AIModel]) -> String?
    func learningPrompts() -> [String: String]
    func reportLearningError(_ error: any Error, source: String)
}

package struct AgentLearningLaunch: Sendable {
    package let mode: PiProcessMode
    package let cwd: URL
    package let arguments: [String]
    package let environment: [String: String]
    package let profile: PiExecutionProfile

    package init(mode: PiProcessMode, cwd: URL, arguments: [String], environment: [String: String], profile: PiExecutionProfile) {
        self.mode = mode
        self.cwd = cwd
        self.arguments = arguments
        self.environment = environment
        self.profile = profile
    }
}
