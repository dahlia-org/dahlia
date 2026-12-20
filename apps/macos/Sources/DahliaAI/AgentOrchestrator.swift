import DahliaDomain
import DahliaFoundation
import Foundation

/// Owns source polling and cursor commits; session execution is supplied by the chat engine.
package actor AgentOrchestrator {

    package weak var chat: (any AgentChatRuntime)?
    package let runtime: any AgentOrchestrationRuntime
    package let agentLocator: PiAgentDirectoryLocator
    package let mcpSettings: @Sendable () -> AgentMCPSettings
    private var persistence: AgentDirectoryStore?
    package let initializeAgentHome: @Sendable (URL, AgentRecord, String) async throws -> Void
    let trashAgentHome: @Sendable (URL) throws -> URL
    var deletingAgents: Set<String> = []
    package let waitForIntakeTimeout: @Sendable () async throws -> Void
    package var intakeTask: Task<Void, Never>?
    package var activeIntake: ActiveIntake?
    package var intakeAttempts: [String: Date] = [:]
    package nonisolated let noticeCooldown = AgentNoticeCooldown()
    private var isStopped = false

    package init(
        chat: any AgentChatRuntime,
        store: AgentDirectoryStore?,
        runtime: any AgentOrchestrationRuntime,
        agentLocator: PiAgentDirectoryLocator,
        mcpSettings: @escaping @Sendable () -> AgentMCPSettings,
        initializeAgentHome: @escaping @Sendable (URL, AgentRecord, String) async throws -> Void,
        waitForIntakeTimeout: @escaping @Sendable () async throws -> Void,
        trashAgentHome: @escaping @Sendable (URL) throws -> URL = AgentHome.moveToTrash
    ) {
        self.initializeAgentHome = initializeAgentHome
        self.chat = chat
        persistence = store
        self.runtime = runtime
        self.agentLocator = agentLocator
        self.mcpSettings = mcpSettings
        self.waitForIntakeTimeout = waitForIntakeTimeout
        self.trashAgentHome = trashAgentHome
    }

    package func configureHistory(_ store: AgentDirectoryStore) {
        persistence = store
        isStopped = false
    }

    package func agentStore() throws -> AgentDirectoryStore {
        guard let persistence else { throw PiRuntimeError.invalidProtocolResponse }
        return persistence
    }

    package func inboxService(_ agentID: String = "") throws -> AgentInboxService {
        try agentStore().inbox(agentID)
    }

    package func validateBotActivity(source: AgentSourceRecord? = nil) throws {
        try Task.checkCancellation()
        let inbox = try inboxService()
        guard !isStopped, runtime.isConfigured, !runtime.recordingActivity.current.isActive,
              try !inbox.isPaused() else { throw CancellationError() }
        if let source {
            guard !deletingAgents.contains(source.agentID), !source.connectionID.isEmpty,
                  mcpSettings().connectionID(for: source.server) == source.connectionID,
                  try inbox.source(source.id).map({ $0.enabled && $0.revision == source.revision }) == true
            else { throw CancellationError() }
        }
    }

    package func intakeContext(threadID: String) throws -> (source: AgentSourceRecord, startedAt: Date) {
        guard let activeIntake, activeIntake.threadID == threadID else { throw CancellationError() }
        try validateBotActivity(source: activeIntake.source)
        return (activeIntake.source, activeIntake.startedAt)
    }

    package func recordingActivityChanged() async {
        if let activeIntake { await expireIntake(activeIntake.threadID) }
    }

    package func expireIntake(_ threadID: String) async {
        guard activeIntake?.threadID == threadID else { return }
        activeIntake = nil
        intakeTask?.cancel()
        await chat?.cancelIntakeOpening(threadID)
    }

    package func stop() async {
        isStopped = true
        let task = intakeTask
        task?.cancel()
        if let activeIntake { await expireIntake(activeIntake.threadID) }
        await task?.value
    }

    package struct IntakePages {
        // Opaque bridge identities retain byte equality throughout the graph.
        var continuations: [Data: Data] = [:]
        var roots: Set<Data> = []
        var invalid = false

        mutating func record(request: String, next: String, root: Bool, hasMore: Bool) {
            let request = Data(request.utf8)
            let next = Data(next.utf8)
            if hasMore, next.isEmpty { invalid = true }
            if let previous = continuations[request], previous != next { invalid = true }
            continuations[request] = next
            if root { roots.insert(request) }
        }

        var isComplete: Bool {
            guard !invalid else { return false }
            var reached: Set<Data> = []
            for root in roots {
                var path: Set<Data> = []
                var request = root
                while true {
                    guard path.insert(request).inserted, let next = continuations[request] else { return false }
                    reached.insert(request)
                    if next.isEmpty { break }
                    request = next
                }
            }
            return reached.count == continuations.count
        }
    }

    package struct ActiveIntake {
        let source: AgentSourceRecord
        let threadID: String
        let account: String
        let startedAt: Date
        var recorded = 0
        var failedRecords = 0
        var readFailed = false
        var readSucceeded = false
        var seen: Set<String> = []
        var sourceURLs: [String: URL] = [:]
        var pages = IntakePages()
    }

    /// Housekeeping chore for the app account. Recording stops new work and closes an intake in progress.
    package func drainAlwaysOn(now: Date = .now) async {
        guard !isStopped, let chat else { return }
        do {
            try await runtime.requireConfigured()
            // Puts each agent's home back when its files were changed outside Dahlia.
            for agent in try await agentStore().all() where !deletingAgents.contains(agent.id) {
                do { _ = try botHome(agent) } catch { runtime.reportAgentError(error, source: "agentHome") }
            }
            let account = AppAccount.key
            let inbox = try inboxService()
            try inbox.cleanEvents(now: now)
            let paused = try inbox.isPaused()
            let stop = isStopped || paused || runtime.recordingActivity.current.isActive || !runtime.isConfigured
            if let activeIntake, try activeIntake.account != account || stop
                || inbox.source(activeIntake.source.id).map({
                    $0.enabled && $0.revision == activeIntake.source.revision && mcpSettings().connectionID(for: $0.server) == $0.connectionID
                }) != true {
                await expireIntake(activeIntake.threadID)
            }
            await chat.closeBotRuns(stop: stop)
            guard !stop else { return }
            if try inbox.hasCalendarSource() {
                let snapshot = await chat.currentCalendarSnapshot()
                try validateBotActivity()
                try inbox.reconcileCalendar(snapshot, now: now)
            }
            try validateBotActivity()
            try inbox.fireTimers(now: now)
            try startBotRuns(now: now)
            guard !isStopped, intakeTask == nil else { return }
            let due = try inbox.dueSources(now: now).first { source in
                intakeAttempts[source.id].map { $0.addingTimeInterval(Double(source.intervalMinutes) * 60) <= now } ?? true
            }
            guard let due else { return }
            intakeAttempts[due.id] = now
            intakeTask = Task { await self.runIntake(due, now: now) }
        } catch is CancellationError {
            return
        } catch {
            if runtime.isConfigured { runtime.reportAgentError(error, source: "agentAlwaysOnDrain") }
        }
    }

    private func runIntake(_ source: AgentSourceRecord, now: Date) async {
        guard let chat else { return }
        var threadID: String?
        let startedAt = now
        var run = AgentSystemRunRecord(
            id: UUID.v7().uuidString, accountID: AppAccount.key, task: "intake", status: "running",
            summary: source.name, report: "", startedAt: startedAt, finishedAt: nil
        )
        do {
            let initial = run
            try agentStore().beginIntakeRun(initial)
            try validateBotActivity(source: source)
            let agent = try agent(source.agentID)
            guard mcpSettings().piServers[source.server] != nil else {
                throw AgentInboxService.Failure(message: "MCP server \(source.server) is not registered.")
            }
            guard runtime.intakeSkillURL() != nil else { throw PiRuntimeError.helperNotBundled }
            let thread = try agentStore().intakeThread(sourceID: source.id, now: startedAt)
            threadID = thread
            activeIntake = ActiveIntake(source: source, threadID: thread, account: AppAccount.key, startedAt: startedAt)
            // The app fixes the range, pinned once Pi is ready to read; observed continuation pages must complete before
            // it advances.
            let since = source.cursor ?? AgentInboxService.intakeFloor(startedAt)
            let effort = agent.settings.intakeChoice?.effort ?? ""
            var intake = ChatRunRecord(
                id: UUID.v7(), threadID: thread, rootRunID: UUID.v7(), status: "running", input: "", model: nil, effort: effort,
                approvalMethod: ChatApprovalMethod.ask.rawValue, createdAt: startedAt
            )
            intake.origin = "intake"
            intake.profile = PiExecutionProfile.intake.rawValue
            try validateBotActivity(source: source)
            let timeout = Task { try? await self.waitForIntakeTimeout()
                if !Task.isCancelled { await self.expireIntake(thread) }
            }
            defer { timeout.cancel() }
            try await chat.performIntake(
                intake, inputs: [.text(AgentSourcePrompt.intake(source, since: since))], effort: effort
            ) { [weak self] runID in
                guard let self else { throw CancellationError() }
                return try await self.intakeCompleted(runID: runID, threadID: thread)
            }
            try validateBotActivity(source: source)
            let recorded = activeIntake?.recorded ?? 0
            let complete = activeIntake?.pages.isComplete == true || recorded >= 20
            guard activeIntake?.readFailed == false, activeIntake?.readSucceeded == true, complete
            else { throw AgentInboxService.Failure(message: "The Source read did not complete. The read position was kept.") }
            let inbox = try inboxService()
            let cursor = ISO8601DateFormatter().string(from: startedAt)
            guard activeIntake?.failedRecords == 0 else { throw AgentInboxService.Failure(message: "A record batch was refused.") }
            _ = try inbox.commitIntake(
                sourceID: source.id, revision: source.revision, cursor: cursor,
                readCount: activeIntake?.seen.count ?? 0, recordedCount: recorded, limitReached: recorded >= 20
            )
            run.status = "completed"
            run.summary = L10n.agentIntakeSummary(source: source.name, count: recorded)
        } catch {
            if let threadID { await chat.closeSession(threadID) }
            run.status = error is CancellationError ? "interrupted" : "failed"
            run.report = error.localizedDescription
        }
        run.finishedAt = .now
        persistIntakeOutcome(run)
        intakeTask = nil
        activeIntake = nil
    }

    /// Persist the terminal state synchronously even when the deadline cancelled the owning task.
    private func persistIntakeOutcome(_ run: AgentSystemRunRecord) {
        do { try agentStore().finishIntake(run) } catch { runtime.reportAgentError(error, source: "agentIntakeFinish") }
    }

    /// Display readers can overflow; only the service's saved run outcome decides whether intake completed.
    private func intakeCompleted(runID: UUID, threadID: String) throws -> Bool {
        guard let intake = activeIntake, intake.threadID == threadID else { throw CancellationError() }
        try validateBotActivity(source: intake.source)
        guard let run = try agentStore().run(id: runID) else { throw CancellationError() }
        switch run.status {
        case "completed": return true
        case "interrupted": throw CancellationError()
        case "failed": throw PiRuntimeError.turnFailed("Intake failed.")
        default: return false
        }
    }

    /// The intake thread's process: only the Source's server and `event_record`, in its agent's home, on the thread's new
    /// session. The intake model follows the session's arguments, since Pi takes the last `--model`.
    package func makeIntakeConnection(threadID: String, sessionArguments: [String]) async throws -> (connection: PiRPCConnection, effort: String) {
        guard let source = activeIntake?.source, activeIntake?.threadID == threadID else { throw CancellationError() }
        let agent = try agent(source.agentID)
        let servers = mcpSettings().piServers
        guard servers[source.server] != nil else { throw AgentInboxService.Failure(message: "MCP server \(source.server) is not registered.") }
        guard let skill = runtime.intakeSkillURL() else { throw PiRuntimeError.helperNotBundled }
        try runtime.prepareIntakeMCP(agentURL: agentLocator.agentURL())
        try validateBotActivity(source: source)
        let definition = agent.settings.definition
        let tools = AgentWorkerTools.tools(
            ["event_record", "mcp__\(source.server)__*"], denied: definition?.tools.denied ?? [],
            allowed: definition?.tools.allowed, worker: false
        )
        let connection = try await runtime.connect(
            AgentLearningLaunch(
                mode: .chat, cwd: botHome(agent),
                arguments: sessionArguments + [
                    "-e", "builtin:mcp", "--tools", tools.joined(separator: ","),
                    "--system-prompt", Self.intakeSystemPrompt, "--skill", skill.path,
                ] + Self.intakeModelArguments(agent.settings.intakeChoice),
                // The only server intake may call; the extension blocks the rest and every tool that is not read-only.
                environment: [
                    "DAHLIA_PI_MCP_SERVERS": AgentLearningText.json([source.server]),
                    "DAHLIA_PI_INTAKE_SERVICE": source.service,
                    "DAHLIA_PI_AGENT_ALLOWED_TOOLS": AgentLearningText.json(definition?.tools.allowed),
                    "DAHLIA_PI_AGENT_DISALLOWED_TOOLS": AgentLearningText.json(definition?.tools.denied ?? []),
                    "DAHLIA_PI_MCP_CONFIG": AgentLearningText.json(servers.filter { $0.key == source.server }),
                ],
                profile: .intake
            )
        ) { [weak self] method, payload in
            guard let self else { throw CancellationError() }
            return try await self.intakeTool(method, payload: payload, source: source)
        }
        return (connection, agent.settings.intakeChoice?.effort ?? "")
    }

    private func intakeTool(_ method: String, payload: JSONValue, source: AgentSourceRecord) throws -> JSONValue {
        guard ["eventRecord", "intakeSeen", "intakeReadFailed"].contains(method), activeIntake?.source.id == source.id,
              !runtime.recordingActivity.current.isActive
        else { throw CancellationError() }
        try validateBotActivity(source: source)
        if method == "intakeReadFailed" {
            activeIntake?.readFailed = true
            return .bool(true)
        }
        if method == "intakeSeen" {
            activeIntake?.readSucceeded = true
            let ids = payload.objectValue?["ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
            activeIntake?.seen.formUnion(ids.prefix(1000))
            for (id, value) in payload.objectValue?["links"]?.objectValue ?? [:] where ids.contains(String(id.split(separator: "/").last ?? "")) {
                guard let text = value.stringValue, let url = URL(string: text), url.scheme == "https", url.host() != nil else { continue }
                activeIntake?.sourceURLs[id] = url
            }
            for page in payload.objectValue?["pages"]?.arrayValue ?? [] {
                guard let fields = page.objectValue, let request = fields["requestKey"]?.stringValue,
                      let next = fields["nextRequestKey"]?.stringValue, case let .bool(root)? = fields["root"]
                else {
                    activeIntake?.readFailed = true
                    continue
                }
                activeIntake?.pages.record(request: request, next: next, root: root, hasMore: fields["hasMore"] == .bool(true))
            }
            return .bool(true)
        }
        do {
            let items = try AgentInboxService.items(from: payload)
            let statuses = try inboxService().record(
                items,
                caller: .intake(sourceID: source.id, revision: source.revision), remaining: 20 - (activeIntake?.recorded ?? 0),
                sourceURLs: activeIntake?.sourceURLs ?? [:]
            )
            activeIntake?.recorded += statuses.values.count { $0 == "recorded" }
            return .object([
                "success": .bool(true),
                "recorded": .number(Double(statuses.values.count { $0 == "recorded" })),
                "limit_reached": .bool((activeIntake?.recorded ?? 0) >= 20),
            ])
        } catch let failure as AgentInboxService.Failure {
            activeIntake?.failedRecords += 1
            return .object(["success": .bool(false), "error": .string(failure.message)])
        }
    }
}
