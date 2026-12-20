import DahliaDomain
import DahliaFoundation
import Foundation

/// The agents' threads.
///
/// Each agent is one thread: the user talks with it there, and Dahlia queues an unattended turn in it when its new events
/// wait, telling it only how many. It reads them with `inbox_read` and hands work to ordinary threads with the same thread
/// tools every chat has; a thread it launches is its Task, shown in its side panel until it or the user ends it. Runs
/// nobody sees in the history (those notices, intake, and the tasks it delegates) belong to its own work and run in its
/// home. An agent reaches only its own events, Tasks, Items, and threads. What it does is the user's `SOUL.md`.
package extension ChatSessionEngine {
    // A failed notice, or one that left events undecided, waits this long before the agent is told again.

    /// The prompt of an agent's thread. It names no role: AGENTS.md directs it to the user's SOUL.md for its role.
    nonisolated static func botSystemPrompt(name: String) -> String {
        AgentPrompts.botSystemPrompt(name: name)
    }

    /// How an agent with smart routing on picks a launched thread's model and effort: tiers by task (the axes of Unity
    /// Gateway's task router) mapped to model families, never to one model, so the text outlives the catalog. Nil with
    /// no model to choose from.
    nonisolated static func smartRoutingPrompt(models: [AIModel], directory: ProviderAccountDirectory = ProviderAccountDirectory()) -> String? {
        let eligible = PiRuntimeService.ownProvidersFirst(models.filter { !$0.hidden }, directory: directory) { $0.isEmpty ? nil : $0 } ?? []
        let listed = eligible.map { model in
            let efforts = model.supportedReasoningEfforts.map(\.reasoningEffort).joined(separator: ", ")
            return "- " + model.model + (efforts.isEmpty ? "" : ": effort " + efforts)
        }
        guard !listed.isEmpty else { return nil }
        return """
        Smart routing is on: for every thread_launch, choose model and effort from the task and pass both. What the user \
        asks now, and then SOUL.md, come first when they name a model or an effort.

        Model. Rate the task on each point and take the highest tier any point reaches: Simple, Standard, or Complex.
        - Finding the target: Simple when the task names where to act; Standard when a focused search finds it; Complex \
        when the thread must first work out what needs attention.
        - Scope: Simple for one message, document, or record; Standard for several related ones; Complex across teams, \
        accounts, or systems.
        - Reasoning: Simple for one step with a known answer; Standard for several dependent steps; Complex when the \
        approach itself is open (strategy, design, trade-offs).
        - Live systems: at least Standard when the result depends on current data outside Dahlia or changes something \
        there.
        - Checking: one tier higher when nothing can confirm the result is right.

        Tiers, by model family:
        - Simple (a lookup, a summary, reformatting, a routine reply): the smallest family, such as Claude Haiku, GPT \
        Luna, GLM Flash, or DeepSeek Flash.
        - Standard (most work: research with clear sources, a drafted document, a change in several steps): the middle \
        family, such as Claude Sonnet, GPT Terra, Gemini Flash or Hydrogen, GLM, DeepSeek Pro, or Kimi.
        - Complex (open-ended research, a plan or design, work whose mistake is costly): the largest family, such as \
        Claude Opus, GPT Sol, Gemini Pro, Neon, or Argon, or Kimi Pro.

        For automatic choices, use only a model listed below, exactly as written, and the newest model of the family. \
        Choose the requested tier or the nearest larger family available; if neither is available, use the strongest \
        model listed. When unsure between two tiers, take the higher.

        Provider. When the tier has more than one family listed, choose by what the task is.
        - Claude: the all-rounder, and the first choice for text people will read (replies, documents, summaries) and \
        for judgment about people and tone.
        - GPT: science, math, data analysis, and output that must follow a strict format. GPT Sol is good value: prefer \
        it for Complex work that is not mainly writing.

        Effort. Choose it apart from the model: a larger model does not call for more effort.
        - A model that lists medium (Claude and GPT do): use medium, or low for mechanical work with nothing to \
        work out.
        - A model that lists no medium (DeepSeek and GLM list low, high, max): treat high as its medium. Use high, or \
        low for mechanical work when the model lists low.
        - Use none, minimal, xhigh, or max only when the user asks.
        - For a model with no effort listed, leave effort out.

        Available models:
        \(listed.joined(separator: "\n"))
        """
    }

    /// Fences text so it cannot close its own fence: the markers are longer than any run of `>` inside.
    nonisolated static func fenced(_ text: String) -> String {
        AgentPrompts.fenced(text)
    }

    nonisolated static func inline(_ value: String?) -> String {
        AgentPrompts.inline(value)
    }

    // MARK: - Agents

    func agent(_ id: String) throws -> AgentRecord {
        try history().agents.agent(id)
    }

    /// The agent whose current thread this is: the one whose tools act on its Tasks and inbox.
    func agent(currentThread threadID: String) -> AgentRecord? {
        historyRead("chatCurrentAgent") { try history().agents.agent(currentThread: threadID) }
    }

    /// The approval method the user chose for an agent's workers, when `threadID` is a Task of the agent whose current
    /// thread is `requester`. It stands in for the agent thread's own method, which a notice turn sets to ask.
    func workerApprovalMethod(requester: String, thread threadID: String) -> ChatApprovalMethod? {
        do {
            return try history().agents.workerApprovalMethod(requester: requester, thread: threadID)
        } catch {
            // An unreadable policy must not lift the worker's approval ceiling.
            return .ask
        }
    }

    func workspaceFolders() -> [String: UUID?] {
        guard let root = try? workingDirectory.url(defaults: preferences, create: false) else { return [:] }
        return PiWorkingDirectory.workspaceFolders(root: root)
    }

    /// The agent a thread belongs to: its current conversation, an earlier one, or a task it delegated.
    func agent(ofThread threadID: String) -> AgentRecord? {
        historyRead("chatThreadAgent") { try history().agents.agent(ofThread: threadID) }
    }

    // MARK: - Home and SOUL.md

    /// The agent's home, made what Dahlia expects before its Pi starts in it.
    func botHome(_ agent: AgentRecord) throws -> URL {
        guard !deletingAgentHomes.contains(agent.id) else { throw CancellationError() }
        let home = agentLocator.agentHomeURL(agent.directory)
        try AgentHome.ensure(home, agent: agent, legacyHome: agentLocator.legacyAgentsURL.appending(path: agent.directory)) { identity in
            try history().agents.updateSettings(agent.id) { $0.homeIdentity = identity }
        }
        return home
    }

    /// Pi requests app context after command expansion, without changing the user's command or its arguments.
    func turnContextUpdate(threadID: String, processID: UUID) -> JSONValue {
        guard let session = sessions[threadID], session.processID == processID,
              let turn = session.turn, !turn.stopRequested else { return .null }
        var update: [String: JSONValue] = [:]
        // The setting belongs to this turn's system prompt, separate from the SOUL message.
        let introduction = turn.run.origin == "introduction"
        if session.profile == .bot { update["textOnly"] = .bool(introduction) }
        if session.profile == .bot, let agent = agent(currentThread: threadID) {
            let language = agent.settings.language ?? (introduction ? L10n.languageCode : nil)
            update["languageRule"] = .string(AgentPrompts.languageRule(language))
        }
        if session.profile == .bot {
            update["memoryEnabled"] = .bool(agent(currentThread: threadID) != nil
                && AgentLearningSettings.memoryEnabled(AppAccount.key, defaults: preferences))
        }
        return update.isEmpty ? .null : .object(update)
    }

    // MARK: - The agent's thread

    /// The profile a thread's next Pi process runs with: the bot's for an agent's thread and the tasks it delegated
    /// (subagents that show in no sidebar run in its home, within its own work), otherwise the queued run's.
    func launchProfile(_ threadID: String) throws -> PiExecutionProfile {
        // An intake thread is its agent's too, but an intake run reads its Source with nothing else.
        if scheduledRuns[threadID]?.origin == "intake" { return .intake }
        if try history().isBotThread(threadID) { return .bot }
        return PiExecutionProfile(rawValue: scheduledRuns[threadID]?.profile ?? "interactive") ?? .interactive
    }

    /// Where a thread's Pi process works and what it may reach. An agent (and the tasks it delegates) works in its home
    /// with no file grants and only Dahlia's meetings. Other chats, the threads it launches among them, keep the working
    /// folder, the user's grants (nil), and every registered server (nil).
    func launchScope(_ profile: PiExecutionProfile, threadID: String, workRoot: URL) throws
        -> (cwd: URL, fileAccess: PiFileAccessSettings?, servers: [String]?) {
        guard profile == .bot else { return (workRoot, nil, nil) }
        guard let agent = agent(ofThread: threadID) else { throw AgentInboxService.Failure(message: "Agent not found.") }
        return try (botHome(agent), PiFileAccessSettings(), [])
    }

    /// Show unattended input as a notice without changing the conversation's model or effort.
    func botTurnInputs(_ run: ChatRunRecord, _ inputs: [AgentInput]) throws -> ([AgentInput], notice: JSONValue?) {
        switch run.origin {
        case "introduction":
            return ([.text(AgentPrompts.introduction)], ChatHistoryCodec.notice(L10n.agentBotCreated))
        case "schedule": return (inputs, ChatHistoryCodec.notice(run.input))
        case "restart": return (inputs, ChatHistoryCodec.notice(L10n.chatContinuedAfterRestart))
        case LiveCanvasTranscript.origin: return (inputs, ChatHistoryCodec.notice(LiveCanvasTranscript.notice(run.input)))
        case "bot":
            let waiting = try agent(currentThread: run.threadID).map { try inboxService($0.id).inbox().events.count } ?? 0
            return ([.text(AgentPrompts.botNoticeInput(waiting))], ChatHistoryCodec.notice(L10n.agentBotNotice(waiting)))
        default: return (inputs, nil)
        }
    }

    /// The agent's current thread, made the first time the user opens it or a notice needs it.
    func botThread(_ agentID: String) throws -> String {
        try history().agents.currentThread(agentID: agentID)
    }

    /// Stops what runs in a thread that is no longer an agent's current one.
    func retireBotThread(_ threadID: String) async {
        await interruptActiveTurn(threadID: threadID, turnID: nil, stoppingRequest: false)
        await stopAgentHomeProcess(threadID)
    }

    private func stopAgentHomeProcess(_ threadID: String) async {
        let pending = opening[threadID]
        pending?.cancel()
        _ = try? await pending?.value
        await closeSession(threadID)
    }

    func setAgentHomeDeleting(_ agentID: String, deleting: Bool) async {
        guard deleting else {
            deletingAgentHomes.remove(agentID)
            return
        }
        deletingAgentHomes.insert(agentID)
        let threads = Set(sessions.keys).union(opening.keys).filter { thread in
            agent(ofThread: thread)?.id == agentID || (try? history().agents.workerAgent(thread))?.id == agentID
        }
        for thread in threads {
            await stopAgentHomeProcess(thread)
        }
    }

    func isBotThread(_ threadID: String) -> Bool {
        historyRead("chatIsAgentThread") { try history().isBotThread(threadID) } ?? true
    }

    // MARK: - Notices

    /// A notice that failed, or left events undecided, waits before its agent is told again; otherwise the same events
    /// would be read again at once. The wait is kept in memory: after a restart each agent is told once right away.
    func settleBotNotice(threadID: String, status: String) {
        guard let agentID = agent(currentThread: threadID)?.id else { return }
        let undecided = historyRead("chatAgentUndecidedEvents") { try inboxService(agentID).hasUndecidedEvents() } ?? true
        orchestrator.noticeCooldown.finish(agentID, completed: status == "completed", hasUndecidedEvents: undecided)
    }

    /// Notice turns stop with a pause or a recording; the user's own turns go on.
    func closeBotRuns(stop: Bool) async {
        guard stop else { return }
        let threads = sessions.compactMap { thread, session -> String? in
            guard session.isAgentThread, let turn = session.turn, turn.run.origin != "user" else { return nil }
            return thread
        }
        for thread in threads {
            await abort(threadID: thread, stoppingRequest: false)
        }
    }

    nonisolated static func inboxText(
        events: [AgentEventRecord],
        tasks: [AgentTaskRecord],
        items: [AgentItemRecord],
        sources: [String: String],
        relatedThreads: [String: [String]] = [:]
    ) -> String {
        AgentPrompts.inboxText(events: events, tasks: tasks, items: items, sources: sources, relatedThreads: relatedThreads)
    }

    nonisolated static func describe(_ event: AgentEventRecord, sources: [String: String]) -> String {
        AgentPrompts.describe(event, sources: sources)
    }

    nonisolated static func handedEvents(_ events: [AgentEventRecord], sources: [String: String]) -> String {
        AgentPrompts.handedEvents(events, sources: sources)
    }

    // MARK: - Tools

    /// An agent's own tools act for its current thread; the thread decides which agent, not the model.
    func threadBotTool(_ payload: JSONValue, threadID: String, processID: UUID) async throws -> JSONValue {
        guard let session = sessions[threadID], session.processID == processID,
              let turn = session.turn, !turn.stopRequested, session.profile == .bot,
              let agent = agent(currentThread: threadID) else { throw CancellationError() }
        return try await orchestrator.botTool(
            payload, threadID: threadID, agent: agent, userOrigin: turn.run.origin == "user",
            authorization: turn.authorization,
            approve: { [weak self] payload, reviewed in
                guard let self else { return .cancel }
                return await self.approveBotWrite(
                    payload, reviewed: reviewed, threadID: threadID, processID: processID, turnID: turn.id
                )
            }
        )
    }

    private func approveBotWrite(
        _ payload: JSONValue, reviewed: Bool, threadID: String, processID: UUID, turnID: UUID
    ) async -> ChatApprovalDecision {
        guard let session = sessions[threadID], session.processID == processID,
              session.turn?.id == turnID, session.turn?.stopRequested == false else { return .cancel }
        let asks: Bool = switch effectiveApprovalMethod(threadID) {
        case .ask: true
        case .autoReview: !reviewed
        case .fullAccess: false
        }
        return asks ? await requestApproval(threadID: threadID, payload: payload) : .accept
    }
}
