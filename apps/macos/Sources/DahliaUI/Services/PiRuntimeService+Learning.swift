import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

extension PiRuntimeService: AgentLearningRuntime {
    package func connect(_ request: AgentLearningLaunch, bridge: @escaping PiRPCConnection.Bridge) async throws -> PiRPCConnection {
        try await connect(.init(
            mode: request.mode, cwd: request.cwd, arguments: request.arguments,
            environment: request.environment, profile: request.profile
        ), chatBridge: bridge)
    }

    package nonisolated func prepareReviewModel(account: String, kind: AgentLearningSettings.ReviewKind, models: [AIModel]) -> String? {
        preferences.withDefaults {
            AgentLearningSettings.prepareReviewModel(account, kind: kind, models: models, defaults: $0, directory: directory)
        }
    }

    package nonisolated func learningPrompts() -> [String: String] { HermesLearning.prompts }
    package nonisolated func reportLearningError(_ error: any Error, source: String) {
        FeatureErrorReporter.capture(error, context: ["source": source])
    }
}
