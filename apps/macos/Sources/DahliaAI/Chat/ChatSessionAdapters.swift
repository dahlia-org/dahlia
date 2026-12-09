import DahliaDomain
import DahliaFoundation
import Foundation

package struct ChatSessionAdapters: Sendable {
    package let learning: any AgentLearningRuntime
    package let orchestration: any AgentOrchestrationRuntime
    package let continuesAfterRestart: @Sendable () -> Bool
    package let resolveMCPExecutable: @Sendable () throws -> URL
    package let validateLearningContent: @Sendable (String) throws -> Void
    package let screenshotsDirectory: URL
    package let presetSkillNames: Set<String>
    package let executeOmnigent: @Sendable (String, [String: JSONValue], UUID) async throws -> JSONValue
    package let reportError: @Sendable (any Error, String) -> Void

    package init(
        learning: any AgentLearningRuntime,
        orchestration: any AgentOrchestrationRuntime,
        continuesAfterRestart: @escaping @Sendable () -> Bool,
        resolveMCPExecutable: @escaping @Sendable () throws -> URL,
        validateLearningContent: @escaping @Sendable (String) throws -> Void,
        presetSkillNames: Set<String>,
        screenshotsDirectory: URL,
        reportError: @escaping @Sendable (any Error, String) -> Void,
        executeOmnigent: @escaping @Sendable (String, [String: JSONValue], UUID) async throws -> JSONValue
    ) {
        self.executeOmnigent = executeOmnigent
        self.learning = learning
        self.orchestration = orchestration
        self.continuesAfterRestart = continuesAfterRestart
        self.resolveMCPExecutable = resolveMCPExecutable
        self.validateLearningContent = validateLearningContent
        self.presetSkillNames = presetSkillNames
        self.screenshotsDirectory = screenshotsDirectory
        self.reportError = reportError
    }
}
