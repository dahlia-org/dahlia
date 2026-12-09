import DahliaDomain
import DahliaFoundation
import Foundation

/// hermes-agent-self-evolution for one account skill: the chat tool `skill_optimize` (pi-hermes-skills `optimizer.ts`) runs GEPA in the
/// conversation, and the evolved SKILL.md waits in the skill's history for the user's approval.
package extension AgentLearningEngine {
    /// Starts a run: the skill, the account's other conversations, and the run that records the outcome.
    func optimizerInput(
        _ payload: JSONValue,
        run turn: AgentLearningStore.Turn,
        authorization: TurnAuthorization,
        account: String,
        root: URL
    ) async throws -> JSONValue {
        guard turn.origin == "user" else { throw AgentLearningText.failure("Only a user conversation can optimize skills.") }
        let name = payload.objectValue?["name"]?.stringValue ?? ""
        let before = try await skillService().editableSnapshot(name: name, account: account, root: root)
        guard let data = before.files["SKILL.md"], let raw = String(data: data, encoding: .utf8)
        else { throw AgentLearningText.failure("Skill is not UTF-8 text.") }
        let messages = try await recentRequests(account: account, excluding: turn.threadID)
        let run = try AgentLearningStore.SystemRun(
            id: UUID.v7().uuidString, accountID: account, task: "optimizer", status: "running", summary: name, report: AgentLearningText.json(before),
            startedAt: .now
        )
        try startOptimizer(run, turn: turn, authorization: authorization)
        return .object(["run_id": .string(run.id), "name": .string(name), "raw": .string(raw), "messages": .array(messages)])
    }

    /// Registration and turn validation cannot suspend between checking the owner and recording the run.
    private func startOptimizer(_ run: AgentLearningStore.SystemRun, turn: AgentLearningStore.Turn, authorization: TurnAuthorization) throws {
        try authorization.requireActive()
        guard !isStopped else { throw CancellationError() }
        try learningStore().insertSystemRun(run, authorize: authorization.requireActive)
        optimizerTurns[run.id] = (turn.id, authorization)
    }

    /// Stages an improved skill for approval and finishes the run. Answers whether a proposal was staged.
    func optimizerResult(_ payload: JSONValue, account: String, root: URL) async throws -> JSONValue {
        let object = payload.objectValue ?? [:]
        guard let id = object["run_id"]?.stringValue,
              var run = try await learningStore().systemRun(id: id),
              run.accountID == account, run.task == "optimizer", run.status == "running" else { return .bool(false) }
        guard let owner = optimizerTurns[id], owner.authorization.isActive, !isStopped else {
            try interruptOptimizer(id)
            optimizerTurns[id] = nil
            return .bool(false)
        }
        defer { optimizerTurns[id] = nil }
        let name = run.summary
        var staged = false
        var failure: String?
        do {
            if let error = object["error"]?.stringValue { throw AgentLearningText.failure(error) }
            let number = { (key: String) -> Double in if case let .number(value)? = object[key] { value } else { 0 } }
            let passed = object["constraints"]?.arrayValue?.allSatisfy { $0.objectValue?["passed"] == .bool(true) } ?? false
            let scores = L10n.agentOptimizerScores(baseline: number("baseline_score"), evolved: number("evolved_score"))
            if object["changed"] == .bool(true), passed, number("improvement") > 0, let skill = object["skill"]?.stringValue {
                let before = try JSONDecoder().decode(AgentSkillSnapshot.self, from: Data(run.report.utf8))
                try await skillService()
                    .proposeOptimization(
                        name: name,
                        content: skill,
                        before: before,
                        account: account,
                        root: root,
                        runID: id,
                        authorize: AgentLearningStore.systemRunAuthorization(id: id, check: owner.authorization.requireActive)
                    )
                staged = true
            }
            run.summary = (staged ? L10n.agentOptimizerProposed(name) : L10n.agentOptimizerNoImprovement(name)) + "\n" + scores
            run.report = try String(decoding: JSONEncoder().encode(payload), as: UTF8.self)
            run.status = "completed"
        } catch {
            failure = error.localizedDescription
            run.status = "failed"
            run.summary = name + "\n" + error.localizedDescription
            run.report = ""
        }
        run.finishedAt = .now
        let finished = run
        try await learningStore().finishSystemRun(finished, onlyIfRunning: true)
        if let failure { return .object(["success": .bool(false), "error": .string(failure)]) }
        return .bool(staged)
    }

    /// Every native turn exit also settles tools whose Pi process could no longer call the bridge.
    func finishOptimizers(turnID: UUID) {
        let ids = optimizerTurns.filter { $0.value.turnID == turnID }.map(\.key)
        guard !ids.isEmpty else { return }
        do {
            try learningStore().interruptOptimizers(ids)
            for id in ids {
                optimizerTurns[id] = nil
            }
        } catch { runtime.reportLearningError(error, source: "optimizerRunEnd") }
    }

    private func interruptOptimizer(_ id: String) throws { try learningStore().interruptOptimizers([id]) }

    func recentRequests(account: String, excluding threadID: String) async throws -> [JSONValue] {
        try await learningStore().recentRequests(account: account, excluding: threadID)
    }
}
