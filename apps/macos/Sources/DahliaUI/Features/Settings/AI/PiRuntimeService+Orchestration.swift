import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

extension PiRuntimeService: AgentOrchestrationRuntime {
    package nonisolated func intakeSkillURL() -> URL? { PiBundle.intakeSkillURL(resources: resources) }
    package nonisolated func prepareIntakeMCP(agentURL: URL) throws {
        try PiProviderConfiguration.writeMCPServers([:], agentURL: agentURL)
    }

    package nonisolated func databricksWorkspaces() -> [URL] { directory.databricksConnections().map(\.workspaceURL) }
    package nonisolated func isValidAgentAvatar(avatar: String, color: String) -> Bool { AgentAvatar.isValid(avatar: avatar, color: color) }
    package nonisolated func reportAgentError(_ error: any Error, source: String) { FeatureErrorReporter.capture(error, context: ["source": source])
    }
}
