import DahliaDomain
import DahliaFoundation
import Foundation
import os

/// Owns review and Curator processes independently of interactive session execution.
package actor AgentLearningEngine {
    package let runtime: any AgentLearningRuntime
    package nonisolated let preferences: PreferencesAccess
    package let agentLocator: PiAgentDirectoryLocator
    package nonisolated let interactiveActivity: ChatActivitySource
    package let launchedAt = Date()
    private var persistence: AgentLearningStore?
    package var learningSkills: AgentSkillService?
    package var reviewTask: Task<Void, Never>?
    package var activeReview: (id: String, account: String, connection: PiRPCConnection, kind: String)?
    package var curatorTask: Task<Void, Never>?
    package var activeCurator: (id: String, account: String, connection: PiRPCConnection, consolidating: Bool)?
    package var curatorReport: JSONValue?
    private var didFinishReview: (@Sendable (String, String, UUID) async -> Void)?
    package var optimizerTurns: [String: (turnID: UUID, authorization: TurnAuthorization)] = [:]
    package var isStopped = false

    package init(
        runtime: any AgentLearningRuntime,
        agentLocator: PiAgentDirectoryLocator,
        store: AgentLearningStore?,
        skills: AgentSkillService?,
        activity: ChatActivitySource
    ) {
        self.runtime = runtime
        preferences = runtime.preferences
        self.agentLocator = agentLocator
        persistence = store
        learningSkills = skills
        interactiveActivity = activity
    }

    package func configure(
        store: AgentLearningStore,
        skills: AgentSkillService,
        didFinishReview: @escaping @Sendable (String, String, UUID) async -> Void
    ) {
        persistence = store
        learningSkills = skills
        isStopped = false
        self.didFinishReview = didFinishReview
    }

    package func learningStore() throws -> AgentLearningStore {
        guard let persistence else { throw PiRuntimeError.invalidProtocolResponse }
        return persistence
    }

    package func systemRuns(account: String, limits: [String: Int]) async throws -> [String: [AgentLearningStore.SystemRun]] {
        try await learningStore().systemRuns(account: account, limits: limits)
    }

    package func skillService() throws -> AgentSkillService {
        guard let learningSkills else { throw PiRuntimeError.invalidProtocolResponse }
        return learningSkills
    }

    package func skillsRoot() throws -> URL { try agentLocator.agentURL().appending(path: "skills") }

    package func isInteractiveBusy() -> Bool { interactiveActivity.current.isBusy }

    package func stopAccountRuns(except account: String) async {
        if let activeReview, activeReview.account != account { await runtime.close(activeReview.connection) }
        if let activeCurator, activeCurator.account != account { await runtime.close(activeCurator.connection) }
    }

    package func stop() async {
        isStopped = true
        for owner in optimizerTurns.values {
            owner.authorization.revoke()
        }
        for turnID in Set(optimizerTurns.values.map(\.turnID)) {
            finishOptimizers(turnID: turnID)
        }
        let tasks = [reviewTask, curatorTask].compactMap(\.self)
        tasks.forEach { $0.cancel() }
        if let activeReview { await runtime.close(activeReview.connection) }
        if let activeCurator { await runtime.close(activeCurator.connection) }
        for task in tasks {
            await task.value
        }
    }

    package func splitCombinedReview(_ job: AgentLearningStore.Review) throws { try learningStore().splitCombinedReview(job) }

    package func drainLearningWork() async {
        guard !isStopped else { return }
        do {
            try await runtime.requireConfigured()
            let account = AppAccount.key
            if let activeReview, activeReview.account != account || runtime.recordingActivity.current.isActive || isInteractiveBusy() ||
                AgentLearningStore.effectiveReviewKind(activeReview.kind, account: activeReview.account, preferences: self.preferences) != activeReview
                .kind {
                await runtime.close(activeReview.connection)
            }
            let curatorPolicy = (
                enabled: SkillCuratorSettings.enabled(account, defaults: preferences),
                consolidates: SkillCuratorSettings.consolidate(account, defaults: preferences)
            )
            if let activeCurator, activeCurator.account != account || runtime.recordingActivity.current.isActive || isInteractiveBusy() ||
                !curatorPolicy.enabled || (activeCurator.consolidating && !curatorPolicy.consolidates) {
                await runtime.close(activeCurator.connection)
            }
            try await learningStore().cancelDisabledReviews(account: account)
            guard !runtime.recordingActivity.current.isActive, !isInteractiveBusy() else { return }
            // Reviews and the Curator's consolidation share one background lane.
            guard !isStopped, !isInteractiveBusy(), reviewTask == nil, curatorTask == nil,
                  AgentLearningSettings.reviewEnabled(account, defaults: preferences) else { return }
            if let job = try await learningStore().nextReview(account: account) {
                // The database read suspends; another tick or the Curator can claim the lane meanwhile.
                guard !isStopped, !isInteractiveBusy(), reviewTask == nil, curatorTask == nil, !runtime.recordingActivity.current.isActive,
                      AgentLearningSettings.reviewEnabled(account, defaults: self.preferences) else { return }
                reviewTask = Task { await self.runReview(job) }
            }
        } catch {
            // Missing selected-account authentication is a waiting condition; no other account is substituted.
        }
    }

    package func claimReview(_ job: AgentLearningStore.Review, kind: String) throws -> AgentLearningStore.Review? { try learningStore().claimReview(
        job,
        kind: kind
    ) }

    package func runReview(_ job: AgentLearningStore.Review) async {
        defer { reviewTask = nil
            activeReview = nil
        }
        do {
            guard canStartReview(job) else { return }
            guard let kind = AgentLearningStore.effectiveReviewKind(job.kind, account: job.accountID, preferences: self.preferences) else {
                try await finishReview(job, status: "cancelled")
                return
            }
            guard let job = try claimReview(job, kind: kind) else { return }
            let snapshot = try JSONDecoder().decode(Self.ReviewSnapshot.self, from: Data(job.snapshot.utf8))
            let reviewKind = AgentLearningSettings.ReviewKind.skill
            let models = try await runtime.models(forceRefresh: false)
            guard let model = runtime.prepareReviewModel(account: job.accountID, kind: reviewKind, models: models)
            else { throw PiRuntimeError.requestedModelUnavailable("") }
            let effort = AgentLearningSettings.reviewEffort(job.accountID, kind: reviewKind, defaults: self.preferences)
            let work = try agentLocator.agentURL()
            let args = snapshot.arguments.isEmpty
                ? ["--system-prompt", ChatPrompts.systemPrompt, "--tools", "skills_list,skill_view,skill_manage"]
                : snapshot.arguments
            let connection = try await runtime.connect(
                .init(mode: .chat, cwd: work, arguments: ["--no-session"] + args, environment: snapshot.environment, profile: .review)
            ) { [weak self] method, payload in
                guard let self else { throw CancellationError() }
                return try await self.reviewTool(method, payload: payload, job: job)
            }
            activeReview = (job.id, job.accountID, connection, kind)
            let timeout = Task { try? await Task.sleep(for: .seconds(600))
                if !Task.isCancelled { await self.runtime.close(connection) }
            }
            do {
                try await configureReview(connection, model: model, effort: effort)
                let state = try await connection.request("get_state")
                let window = state.objectValue?["model"]?.objectValue?["contextWindow"]?.intValue
                let tokenBudget = window.map { min(600_000.0, Double($0) * 0.75) } ?? 120_000
                let prompt = (runtime.learningPrompts()[kind + "_review_prompt"] ?? "")
                    + "\n\nYou can only call skill " +
                    "management tools. Other tools will be denied at runtime — do not attempt them.\n\n<conversation_snapshot>\n" +
                    snapshot.conversation + "\n</conversation_snapshot>"
                guard activeReview?.id == job.id,
                      AgentLearningStore.effectiveReviewKind(kind, account: job.accountID, preferences: self.preferences) == kind,
                      !runtime.recordingActivity.current.isActive,
                      runtime.isConfigured else { throw CancellationError() }
                _ = try await connection.request("prompt", PiMessageCodec.prompt([.text(prompt)]))
                let outcome = try await consumeReviewEvents(connection, job: job, kind: kind, tokenBudget: tokenBudget)
                timeout.cancel()
                await runtime.close(connection)
                try await finishReview(job, status: outcome)
            } catch {
                timeout.cancel()
                await runtime.close(connection)
                throw error
            }
        } catch {
            do { try await finishReview(job, status: "interrupted") } catch { runtime.reportLearningError(error, source: "agentReviewFinish") }
        }
        await learningSkills?.finishReview(job.id)
    }

    /// A model error fails the review, which counts toward skipping its range; Pi's abort only interrupts it.
    package nonisolated static func reviewOutcome(lastStopReason: String?) -> String {
        switch lastStopReason {
        case "error", nil: "failed"
        case "aborted": "interrupted"
        default: "completed"
        }
    }

    private func reviewTool(_ method: String, payload: JSONValue, job: AgentLearningStore.Review) async throws -> JSONValue {
        guard let active = activeReview, active.id == job.id, !runtime.recordingActivity.current.isActive,
              runtime.isConfigured, PiExecutionProfile.review.allows(method) else { throw CancellationError() }
        guard AgentLearningSettings.skillReviewEnabled(job.accountID, defaults: self.preferences)
        else { throw AgentLearningText.failure("Skills are unavailable for this review.") }
        let service = try skillService()
        try await service.setCatalog(runtime.skills(), account: job.accountID)
        return try await service.execute(
            method,
            payload: payload,
            account: job.accountID,
            root: skillsRoot(),
            thread: job.threadID,
            review: job.id,
            authorize: Self.reviewAuthorization(job, runtime: runtime)
        )
    }

    package nonisolated static func reviewAuthorization(
        _ job: AgentLearningStore.Review,
        runtime: any AgentLearningRuntime
    ) -> AgentLearningStore.CommitAuthorization {
        AgentLearningStore.reviewAuthorization(id: job.id) {
            try Task.checkCancellation()
            guard runtime.isConfigured, !runtime.recordingActivity.current.isActive,
                  AgentLearningSettings.skillReviewEnabled(job.accountID, defaults: runtime.preferences)
            else { throw CancellationError() }
        }
    }

    package func finishReview(_ job: AgentLearningStore.Review, status: String) async throws {
        if try await learningStore().finishReview(job, status: status), let id = UUID(uuidString: job.id) {
            await didFinishReview?(job.threadID, job.accountID, id)
        }
    }

    private func consumeReviewEvents(
        _ connection: PiRPCConnection, job: AgentLearningStore.Review, kind: String, tokenBudget: Double
    ) async throws -> String {
        var iterations = 0
        var inputTokens = 0.0
        var lastStopReason: String?
        // A process that exits before settling leaves the range unread, like any other interruption.
        var outcome = "interrupted"
        for try await event in connection.events {
            guard AgentLearningStore.effectiveReviewKind(kind, account: job.accountID, preferences: self.preferences) == kind,
                  !runtime.recordingActivity.current.isActive,
                  runtime.isConfigured else { throw CancellationError() }
            if event.objectValue?["type"]?.stringValue == "message_end", let message = event.objectValue?["message"]?.objectValue,
               message["role"]?.stringValue == "assistant" {
                iterations += 1
                lastStopReason = message["stopReason"]?.stringValue
                let usage = message["usage"]?.objectValue ?? [:]
                inputTokens += ["input", "cacheRead", "cacheWrite"].reduce(0.0) { $0 + Double(usage[$1]?.intValue ?? 0) }
                if iterations >= 16 || inputTokens >= tokenBudget {
                    outcome = Self.reviewOutcome(lastStopReason: lastStopReason)
                    break
                }
            }
            if event.objectValue?["type"]?.stringValue == "agent_settled" {
                outcome = event.objectValue?["aborted"] == .bool(true) ? "interrupted" : Self.reviewOutcome(lastStopReason: lastStopReason)
                break
            }
        }
        return outcome
    }

    private func canStartReview(_ job: AgentLearningStore.Review) -> Bool {
        !isStopped && !isInteractiveBusy() && !runtime.recordingActivity.current.isActive &&
            AgentLearningSettings.reviewEnabled(job.accountID, defaults: preferences) && runtime.isConfigured
    }

    private func configureReview(_ connection: PiRPCConnection, model: String, effort: String) async throws {
        if let slash = model.firstIndex(of: "/") {
            _ = try await connection.request(
                "set_model",
                ["provider": .string(String(model[..<slash])), "modelId": .string(String(model[model.index(after: slash)...]))]
            )
        }
        _ = try await connection.request("set_thinking_level", ["level": .string(PiMessageCodec.thinkingLevel(effort))])
    }

}
