import DahliaDomain
import DahliaFoundation
import Foundation

extension AgentLearningEngine {
    package func tool(
        _ method: String,
        payload: JSONValue,
        run: AgentLearningStore.Turn,
        authorization: TurnAuthorization,
        account: String,
        analysisSkill: URL? = nil
    ) async throws -> JSONValue {
        try authorization.requireActive()
        guard !isStopped, runtime.isConfigured else { throw CancellationError() }
        switch method {
        case "skills_list", "skill_view", "skill_manage":
            let service = try skillService()
            try await service.setCatalog(runtime.skills(), account: account)
            try authorization.requireActive()
            if method == "skill_manage", run.origin == "user" {
                try learningReset(thread: run.threadID, column: "skillIterations", authorization: authorization)
            }
            return try await service.execute(
                method, payload: payload, account: account, root: skillsRoot(), thread: run.threadID, analysisSkill: analysisSkill,
                authorize: { _ in try authorization.requireActive() }
            )
        case "optimizerInput":
            return try await optimizerInput(payload, run: run, authorization: authorization, account: account, root: skillsRoot())
        default: throw AgentLearningText.failure("Unknown learning tool.")
        }
    }

    private func learningReset(thread: String, column: String, authorization: TurnAuthorization) throws {
        try learningStore().resetCounter(thread: thread, column: column, authorize: authorization.requireActive)
    }
}
