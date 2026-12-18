import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

/// Chat on Pi. Each open thread owns one `pi --mode rpc` process; GRDB owns history; Pi files hold runtime resume state.
package actor ChatSessionEngine: ChatServicing {
    package nonisolated var providerDirectory: ProviderAccountDirectory { runtime.directory }

    package nonisolated let viewProcesses = AgentViewProcesses()
    package var learningSkills: AgentSkillService?
    package nonisolated let learning: AgentLearningEngine
    package nonisolated let interactiveActivity = ChatActivitySource()
    /// The always-on agent reads one Source at a time; see `ChatSessionEngine+AlwaysOn`.
    package let waitForIntakeTimeout: @Sendable () async throws -> Void
    package lazy var orchestrator = AgentOrchestrator(
        chat: self, store: historyStore.map(\.agents), runtime: adapters.orchestration, agentLocator: agentLocator,
        mcpSettings: mcpSettings, initializeAgentHome: initializeAgentHome, waitForIntakeTimeout: waitForIntakeTimeout
    )
    /// Each agent is one thread; see `ChatSessionEngine+DahliaBot`. A failed or incomplete notice waits before its agent, by
    /// ID, is told again.
    /// The `SOUL.md` text each agent thread's process last received.
    package var botSoulGiven: [String: String] = [:]
    /// Immutable launch-time memory. Each turn supplies any current difference without relying on Pi extension state,
    /// which Pi can recreate when reloading the same session inside this process.
    package var memoryAtLaunch: [String: String] = [:]
    /// Upstream measures Curator idleness from process start as well as from the latest chat activity.
    package let launchedAt = Date()
    var historyStore: ChatThreadStore?

    var recordingActivityTask: Task<Void, Never>?

    package func observeRecordingActivity() {
        guard recordingActivityTask == nil else { return }
        let updates = runtime.recordingActivity.updates()
        recordingActivityTask = Task { [weak self] in
            var isInitialValue = true
            for await activity in updates {
                guard !Task.isCancelled else { return }
                if isInitialValue {
                    isInitialValue = false
                    if !activity.isActive { continue }
                }
                await self?.recordingActivityChanged(activity)
            }
        }
    }

    func recordingActivityChanged(_ activity: RecordingActivity) async {
        if activity.isActive {
            await orchestrator.recordingActivityChanged()
            await closeBotRuns(stop: true)
        }
        await drainLearningWork()
    }

    package func stopRecordingActivityObservation() async {
        let task = recordingActivityTask
        task?.cancel()
        recordingActivityTask = nil
        await task?.value
        await orchestrator.stop()
        await learning.stop()
    }

    deinit { recordingActivityTask?.cancel() }

    package func configureNativeTools(
        settings: any ChatSettingsTools,
        prepareTranscriptInputs: (@Sendable ([AgentInput]) async -> [AgentInput])? = nil,
        calendarSnapshot: @escaping @Sendable () async -> AgentCalendarSnapshot
    ) {
        settingsTools = settings
        if let prepareTranscriptInputs { self.prepareTranscriptInputs = prepareTranscriptInputs }
        self.calendarSnapshot = calendarSnapshot
    }

    package func configureHistory(_ store: ChatThreadStore) async throws {
        await runtime.observeProviderChanges { [weak self] in await self?.providerAccountsDidChange() }
        observeRecordingActivity()
        historyStore = store
        await orchestrator.configureHistory(store.agents)
        let skills = store.skills(presetSkillNames: adapters.presetSkillNames, validateContent: adapters.validateLearningContent)
        learningSkills = skills
        await learning.configure(
            store: store.learning(preferences: preferences),
            memory: store.memory(validateContent: adapters.validateLearningContent), skills: skills,
            didFinishReview: { [weak self] thread, account, id in
                await self?.learningReviewFinished(thread: thread, account: account, id: id)
            }
        )
        try store.recoverInterruptedThreads(continuing: adapters.continuesAfterRestart())
        let interrupted = try await store.learning(preferences: preferences).recoverInterruptedWork()
        for review in interrupted {
            try await learning.finishReview(review, status: "interrupted")
        }
    }

    package func hasInteractiveWork() -> Bool {
        !startingTurns.isEmpty || sessions.values.contains(where: { $0.turn != nil })
    }

    package func learningReviewFinished(thread: String, account: String, id: UUID) {
        settledRuns[thread] = (account, id)
        publishStates()
    }

    package func history() throws -> ChatThreadStore {
        guard let historyStore else { throw PiRuntimeError.invalidProtocolResponse }
        return historyStore
    }

    /// Optional projections may fall back, but a failed durable read must remain observable.
    func historyRead<Value>(_ operation: String, _ read: () throws -> Value?) -> Value? {
        do { return try read() } catch {
            adapters.reportError(error, operation)
            return nil
        }
    }

    /// The one exit of a run. Every way a run ends passes here, so none skips saving its status, telling views which
    /// run settled, publishing, starting what was queued behind it, or delivering its result.
    package func endRun(
        _ runID: UUID,
        threadID: String,
        accountID: String,
        status: String,
        undelivered steers: [JSONValue] = [],
        savingThread: Bool = true,
        savingRun: Bool = true
    ) {
        transcriptDeliveries[runID] = nil
        Task { await learning.finishOptimizers(turnID: runID) }
        if savingRun {
            do {
                try history().finishRun(runID, threadID: threadID, status: status, undelivered: steers, updatingThread: savingThread)
            } catch {
                adapters.reportError(error, "chatHistoryRunEnd")
            }
        }
        if let run = historyRead("chatHistoryRunEndRead", { try history().run(id: runID) }) {
            if run.origin == "intake" {
                let processID = sessions[threadID]?.processID
                Task { await self.closeIdleSession(threadID, processID: processID) }
            } else if run.origin == "bot" {
                settleBotNotice(threadID: threadID, status: status)
            } else if run.origin == "user" {
                enqueueLearningReview(run, account: accountID)
            }
        }
        settledRuns[threadID] = (accountID, runID)
        publishStates()
        runDidSettle(threadID, accountID: accountID)
        if let session = sessions[threadID], session.providerGeneration != providerGeneration {
            let processID = session.processID
            Task {
                await self.closeIdleSession(threadID, processID: processID)
            }
        }
    }

    /// A provider account was added or removed. Idle chats close now and reopen with it on their next message; a
    /// running turn finishes on the process it started on, which closes after it.
    package func providerAccountsDidChange() async {
        providerGeneration += 1
        for (threadID, session) in sessions {
            await closeIdleSession(threadID, processID: session.processID)
        }
    }

    /// The settle handler has already saved the thread's status and undelivered steers, and fails the turn if that throws.
    func endSettledRun(_ runID: UUID, threadID: String, threadStatus: String) {
        guard sessions[threadID] != nil else { return }
        let account = AppAccount.key
        endRun(
            runID,
            threadID: threadID,
            accountID: account,
            status: threadStatus == "idle" ? "completed" : threadStatus,
            savingThread: false,
            savingRun: false
        )
    }

    /// Ends the turn a removed session still held, if any; without one only the published state changes.
    func endTurn(of session: Session, threadID: String, status: String) {
        guard let turn = session.turn else { return publishStates() }
        endRun(turn.id, threadID: threadID, accountID: AppAccount.key, status: status, undelivered: turn.pendingSteers.map(\.item))
    }

    /// One live Pi process for a thread. Its GRDB history outlives the process.
    package struct Session {
        var intakeToolCalls = 0
        let processID: UUID
        let providerGeneration: Int
        let connection: PiRPCConnection
        let fileAccess: PiFileAccessSettings
        var scopedWorker: ScopedWorker?
        var analysisSkill: URL?
        var approvalMethod: ChatApprovalMethod?
        var model: String?
        var effort: String?
        var turn: Turn?
        /// The MCP servers chat may call, and those Pi reported as needing sign-in during this process.
        var reviewArguments: [String] = []
        var reviewMemoryPrompt: String?
        var reviewEnvironment: [String: String] = [:]
        var profile: PiExecutionProfile = .interactive
        var isAgentThread = false
        var memoryEnabled = true
        var omnigentConnectionID: UUID?
        var mcpServers: Set<String> = []
        var mcpServersNeedingSignIn: [String] = []
    }

    package struct PendingSteer {
        var item: JSONValue
        var finishID: String?
    }

    package struct Turn {
        let id: UUID
        let wireID: String
        let authorization = TurnAuthorization()
        var broadcast = ChatTurnBroadcast()
        var run: ChatRunRecord
        var messageIndex = 0
        var lastError: String?
        /// The provider of the reply that failed, which names a failed sign-in.
        var lastErrorProvider: String?
        var pendingApprovals: [String: CheckedContinuation<ChatApprovalDecision, Never>] = [:]
        /// Set by a stop, so a tool of this turn that is waiting on other threads returns at once.
        var stopRequested = false
        var nativeToolTasks: [UUID: Task<JSONValue, Never>] = [:]
        /// Steers Pi has queued. Each is stored when Pi delivers it, so history keeps it after the reply it interrupted.
        var pendingSteers: [PendingSteer] = []
        /// Pi reports the turn's own prompt first; it is already stored when the turn begins.
        var sawPrompt = false
        /// A `/compact` turn, which ends with Pi's manual compaction instead of an agent run.
        var compacts = false
        var defersSteering = false
        /// SOUL snapshot handed to Pi after command expansion; committed only when the prompt is accepted.
        var soulDelivery: String?
    }

    package let adapters: ChatSessionAdapters
    package nonisolated var modelChanges: RevisionSignal { runtime.modelChanges }
    package let runtime: PiRuntimeService
    let workingDirectory: PiWorkingDirectory
    package let agentLocator: PiAgentDirectoryLocator
    package let initializeAgentHome: @Sendable (URL, AgentRecord, String) async throws -> Void
    package let mcpExecutableURL: URL?
    let reviewModel: @Sendable () -> String
    let reviewTriageEnabled: @Sendable () -> Bool
    let customInstructions: @Sendable () -> String
    var prepareTranscriptInputs: @Sendable ([AgentInput]) async -> [AgentInput]
    package var transcriptDeliveries: [UUID: LiveCanvasTranscript.Delivery] = [:]
    let userProfile: @Sendable () async -> String
    package var settingsTools: (any ChatSettingsTools)?
    package var calendarSnapshot: @Sendable () async -> AgentCalendarSnapshot
    package let calendarWriter: any AgentCalendarWriting
    package let mcpSettings: @Sendable () -> AgentMCPSettings
    /// The Databricks workspace whose Omnigent chat may call, or nil while the account has it off.
    package let omnigentConnection: @Sendable () -> UUID?
    let fileAccessSettings: @Sendable () -> PiFileAccessSettings
    package var sessions: [String: Session] = [:]
    var opening: [String: Task<PiRPCConnection, any Error>] = [:]
    var leases: [String: Set<UUID>] = [:]
    enum TurnStart {
        case preparing, automaticAgentTurn
        case handingOff(CheckedContinuation<Void, Never>)
    }

    /// A thread stays reserved while Pi starts and while an automatic agent turn hands off to the user's turn.
    var startingTurns: [String: TurnStart] = [:]
    /// New threads have no session file until their first turn; Pi creates it then.
    var newThreads: [String: (directory: URL, model: String)] = [:]
    /// Provisional Pi session IDs; the accepted opening Item makes each binding durable.
    var freshSessions: [String: String] = [:]
    /// Names set before the thread's process runs, applied when it opens.
    var pendingNames: [String: String] = [:]
    package var stateReaders: [UUID: AsyncStream<[ChatRuntimeState]>.Continuation] = [:]
    /// The method the user chose in each thread during this app session. It outlives the thread's process, so a run that
    /// starts with no user present never has to guess it. After a restart every thread is back at Auto review.
    package var chosenApprovalMethods: [String: ChatApprovalMethod] = [:]
    /// Inputs already delivered as a steer, by requester, user request, and retry key, so a retry is not delivered twice.
    package var steeredRequests: [String: ChatRunRecord] = [:]
    /// The W3C trace context of the thread tool call that queued a run, by run ID, and of calls that steered a running
    /// run, by thread ID. pi-otel-exporter reads each once through `otel_context`. Memory only.
    package struct TraceContext: Sendable {
        let traceparent: String
        let generation: UUID
    }

    package var traceParents: [UUID: TraceContext] = [:]
    package var traceLinks: [String: [TraceContext]] = [:]
    /// The last run each thread ended in this app session. Views compare it with the run they displayed.
    package var settledRuns: [String: (accountID: String, runID: UUID)] = [:]
    package var scheduledRuns: [String: ChatRunRecord] = [:]
    package var schedulingAccounts: Set<String> = []
    package var waitingParents: Set<String> = []
    package var stoppingAccounts: Set<String> = []
    /// Pi reads providers at process start. Keep the revision on each process until it is replaced, even if idle cleanup loses a race.
    package var providerGeneration = 0

    package nonisolated let preferences: PreferencesAccess

    package init(
        adapters: ChatSessionAdapters,
        runtime: PiRuntimeService,
        historyStore: ChatThreadStore? = nil,
        workingDirectory: PiWorkingDirectory = PiWorkingDirectory(),
        agentLocator: PiAgentDirectoryLocator = PiAgentDirectoryLocator(),
        mcpExecutableURL: URL? = nil,
        reviewModel: (@Sendable () -> String)? = nil,
        reviewTriageEnabled: (@Sendable () -> Bool)? = nil,
        customInstructions: (@Sendable () -> String)? = nil,
        // nil reads the profile beside `agentLocator`'s agents, so a test's locator never reads the user's.
        userProfile: (@Sendable () async -> String)? = nil,
        mcpSettings: (@Sendable () -> AgentMCPSettings)? = nil,
        waitForIntakeTimeout: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(600)) },
        calendarSnapshot: @escaping @Sendable () async -> AgentCalendarSnapshot = { AgentCalendarSnapshot() },
        calendarWriter: any AgentCalendarWriting,
        fileAccessSettings: (@Sendable () -> PiFileAccessSettings)? = nil,
        omnigentConnection: @escaping @Sendable () -> UUID?,
        prepareTranscriptInputs: @escaping @Sendable ([AgentInput]) async -> [AgentInput] = { $0 },
        initializeAgentHome: @escaping @Sendable (URL, AgentRecord, String) async throws -> Void = { home, agent, soul in
            try AgentHome.create(home, agent: agent, instructions: ChatSessionEngine.botSystemPrompt(name: agent.name), soul: soul)
        }
    ) {
        self.adapters = adapters
        self.runtime = runtime
        self.preferences = runtime.preferences
        self.historyStore = historyStore
        let skills = historyStore.map { $0.skills(presetSkillNames: adapters.presetSkillNames, validateContent: adapters.validateLearningContent) }
        self.learningSkills = skills
        learning = AgentLearningEngine(
            runtime: adapters.learning, agentLocator: agentLocator,
            store: historyStore.map { $0.learning(preferences: runtime.preferences) },
            memory: historyStore.map { $0.memory(validateContent: adapters.validateLearningContent) }, skills: skills,
            activity: interactiveActivity
        )
        self.workingDirectory = workingDirectory
        self.agentLocator = agentLocator
        self.initializeAgentHome = initializeAgentHome
        self.mcpExecutableURL = mcpExecutableURL
        self.mcpSettings = mcpSettings ?? { AgentMCPSettings.load(defaults: runtime.preferences) }
        self.waitForIntakeTimeout = waitForIntakeTimeout
        self.calendarSnapshot = calendarSnapshot
        self.calendarWriter = calendarWriter
        self.fileAccessSettings = fileAccessSettings ?? { PiFileAccessSettings.load(defaults: runtime.preferences) }
        self.reviewModel = reviewModel ?? { AgentAutoReviewSettings.model(defaults: runtime.preferences) }
        self.reviewTriageEnabled = reviewTriageEnabled ?? { AgentAutoReviewSettings.triageEnabled(defaults: runtime.preferences) }
        self.customInstructions = customInstructions ?? { AgentChatInstructions.load(defaults: runtime.preferences) }
        self.prepareTranscriptInputs = prepareTranscriptInputs
        self.userProfile = userProfile ?? { await UserProfile.load(locator: agentLocator, preferences: runtime.preferences) }
        self.omnigentConnection = omnigentConnection
    }

}
