import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    static let learningToolMethods = [
        "context_update", "skills_list", "skill_view", "skill_manage", "optimizerInput",
    ]

    func enqueueLearningReview(_ run: ChatRunRecord, account: String) {
        Task {
            do {
                try await enqueueReview(run, account: account)
                await drainLearningWork()
            } catch { adapters.reportError(error, "agentReviewEnqueue") }
        }
    }

    func learningToolResult(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async -> JSONValue {
        do {
            return try await learningTool(method, payload: payload, threadID: threadID, processID: processID)
        } catch {
            return .object(["success": .bool(false), "error": .string(error.localizedDescription)])
        }
    }

    func memoryService() throws -> AgentMemoryService {
        try history().memory
    }

    func skillService() throws -> AgentSkillService {
        if let learningSkills { return learningSkills }
        let service = try history().skills(presetSkillNames: adapters.presetSkillNames, validateContent: adapters.validateLearningContent)
        learningSkills = service
        return service
    }

    func skillsRoot() throws -> URL {
        try agentLocator.agentURL().appending(path: "skills")
    }

    func learningTool(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async throws -> JSONValue {
        guard let session = sessions[threadID], session.processID == processID, let turn = session.turn, !turn.stopRequested,
              runtime.isConfigured,
              sessions[threadID]?.processID == processID, sessions[threadID]?.turn?.id == turn.id,
              sessions[threadID]?.turn?.stopRequested == false else { throw CancellationError() }
        let account = AppAccount.key
        if method == "context_update" { return turnContextUpdate(threadID: threadID, processID: processID) }
        guard session.profile.allows(method) else { throw AgentLearningText.failure("Tool unavailable for this execution profile.") }
        return try await learning.tool(
            method, payload: payload, run: turn.run,
            authorization: turn.authorization, account: account, analysisSkill: session.analysisSkill
        )
    }

    func learningCount(thread: String, column: String) throws {
        // Agent threads can contain external mail, so they never feed skill reviews.
        guard column == "skillIterations", !isBotThread(thread) else { return }
        try history().countLearningIteration(thread: thread, column: column)
    }

    func enqueueReview(_ run: ChatRunRecord, account: String) async throws {
        guard !isBotThread(run.threadID) else { return }
        let session = sessions[run.threadID]
        let snapshot = AgentLearningEngine.ReviewSnapshot(
            conversation: "", arguments: session?.reviewArguments ?? [],
            environment: session?.reviewEnvironment ?? [:]
        )
        try await learning.enqueueReview(run, account: account, launch: snapshot)
    }

    internal func scheduleDreaming(now: Date = .now) {
        guard dreamTask == nil, now >= nextDreamCheck, historyStore != nil, AgentDream.isReady(self),
              let cutoff = AgentDream.cutoff(now: now, calendar: .current) else { return }
        nextDreamCheck = now.addingTimeInterval(300)
        dreamTask = Task {
            defer { dreamTask = nil }
            do { try await AgentDream.run(chat: self, cutoff: cutoff) } catch { adapters.reportError(error, "agentDreamSchedule") }
        }
    }

    func drainLearningWork() async {
        await scheduleRuns(accountID: AppAccount.key)
        await deliverResults(accountID: AppAccount.key)
        await learning.drainLearningWork()
        scheduleDreaming()
    }
}
