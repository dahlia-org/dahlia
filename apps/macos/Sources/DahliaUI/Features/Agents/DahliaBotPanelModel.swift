import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// An agent's side panel and its event source editor: the Items that need the user, its Tasks, the Sources intake
/// reads, `SOUL.md`, and the events intake recorded, all of the agent shown in `agentID`. The database and the home
/// folder are read off MainActor through `ChatSessionEngine`.
@MainActor
@Observable
package final class DahliaBotPanelModel {
    package enum Tab: CaseIterable {
        case inbox, events, settings

        package var title: String {
            switch self {
            case .inbox: L10n.agentBotInboxTab
            case .events: L10n.agentAlwaysOnEvents
            case .settings: L10n.agentBotSettings
            }
        }

        package var systemImage: String {
            switch self {
            case .inbox: "tray"
            case .events: "clock"
            case .settings: "gearshape"
            }
        }
    }

    package var tab = Tab.inbox

    /// Set the target before its tab, so resetting the previous agent cannot consume the destination.
    package func open(agentID: String, tab: Tab?) {
        self.agentID = agentID
        if let tab { self.tab = tab }
    }

    /// Settings live in the main window. Adopt its chat before publishing the panel's target.
    @discardableResult
    package func open(
        agentID: String,
        thread: ChatThreadSummary,
        tab: Tab?,
        using coordinator: ChatCoordinator,
        onDisplacedSession: @escaping @MainActor (ChatSessionID) -> Void,
        isCurrent: @MainActor () -> Bool
    ) async -> Bool {
        _ = await coordinator.openHistoryThread(
            thread, showDockedSidebar: false, reattachDetachedSession: tab != nil, onDisplacedSession: onDisplacedSession
        )
        guard !Task.isCancelled, isCurrent(), coordinator.dockedSession.backendThreadID == thread.id else { return false }
        open(agentID: agentID, tab: tab)
        return true
    }

    package typealias TaskPage = (active: [AgentTaskRecord], finished: [AgentTaskRecord])
    package struct Draft: Equatable {
        package var id: String?
        package var name = ""
        package var server = ""
        package var instructions = ""
        package var intervalMinutes = 15
        package var allowedSenders = ""
        package var allowedDomains = ""
        package var dailyEnabled = true
        package var dailyTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
        package var leadEnabled = true
        package var leadHours = 24.0
        package var meetingStarted = false
        package var meetingEnded = true
        var needsMeetingEvent: Bool { kind == "meeting" && !meetingStarted && !meetingEnded }
        package var kind = "mcp"
        /// `mail`, `slack`, or empty, as `AgentSourceRecord.service`.
        package var service = ""
        package var addressedOnly = true
        package var slackScope = AgentSourceOptions.SlackScope.mentions
        package var includeChannels = ""
        package var excludeChannels = ""
        package var weeklyEnabled = false
        package var weekday = 2
        package var weeklyTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: .now) ?? .now
        package var acceptedOnly = false
    }

    package static let intervals = [5, 15, 30, 60]
    package static let taskPage = 30
    package static let inboxPage = 30

    package struct InboxObservationID: Hashable {
        package var agentID: String?
        package var limit: Int

        package init(agentID: String? = nil, limit: Int) {
            self.agentID = agentID
            self.limit = limit
        }
    }

    package var inboxObservationID: InboxObservationID { InboxObservationID(agentID: agentID, limit: itemLimit) }
    package private(set) var itemLimit = inboxPage
    package private(set) var hasMoreItems = false

    package var sources: [AgentSourceRecord] = []
    var scheduleStatuses: [String: String] = [:]
    package var events: [AgentEventRecord] = []
    struct TimerDraft {
        let original: AgentTimerRecord
        var note: String
        var id: String { original.id }

        init(_ timer: AgentTimerRecord) {
            original = timer
            note = timer.note
        }
    }

    var editingTimer: TimerDraft?
    package var timers: [AgentTimerRecord] = [] {
        didSet {
            if let editingTimer, !timers.contains(where: { $0.id == editingTimer.id }) { self.editingTimer = nil }
        }
    }

    package var servers: [String] = []
    package var connections: [String: String] = [:]
    /// Each server's service, for its logo and name.
    package var services: [String: String] = [:]
    /// Each server's provider as the connector settings name it, to tell servers of one service apart.
    package var providers: [String: String] = [:]
    package var paused = false
    package var draft: Draft?
    package var items: [AgentItemRecord] = []
    /// Each Task's Thread, by Task, for the Items that belong to one.
    package var taskThreads: [String: String] = [:]
    /// Typed answers to questions, by Item.
    package var answers: [String: String] = [:]
    package var activeTasks: [AgentTaskRecord] = []
    package var finishedTasks: [AgentTaskRecord] = []
    package var hasMoreFinishedTasks = false
    package private(set) var isLoadingFinishedTasks = false
    package var soul = ""
    /// The agent's main language; empty follows the conversation.
    package internal(set) var language = ""
    package var models: [AIModel] = []
    package internal(set) var areSettingsLoaded = false
    /// Empty follows the default: Pi's model for intake, the conversation's for notices. Saved on the agent.
    package internal(set) var intakeModel = ""
    package internal(set) var unattendedModel = ""
    package internal(set) var intakeEffort = ""
    package internal(set) var unattendedEffort = ""
    /// Whether the agent picks each launched thread's model and effort. Saved on the agent.
    package internal(set) var smartRouting = true
    /// The approval method of the threads the agent launches. Saved on the agent.
    package internal(set) var workerApprovalMethod = ChatApprovalMethod.autoReview
    /// The `AgentWorkerTools` patterns the agent's workers go without. Saved on the agent.
    package internal(set) var workerDeniedTools: [String] = []
    /// The servers the workers' tool switches name.
    package internal(set) var workerToolServers: [AgentMCPServer] = []

    /// The text being edited, while the user edits `SOUL.md`.
    package var soulDraft: String?
    package internal(set) var isSavingSoul = false
    package var error: String?
    package var isBusy = false

    /// The agent shown; changing it clears what the previous one showed.
    package var agentID: String? {
        didSet {
            guard agentID != oldValue else { return }
            reset(for: agentID)
        }
    }

    let onOpenThread: @MainActor (String) -> Void
    let service: ChatSessionEngine
    private let runtime: PiRuntimeService

    package init(
        service: ChatSessionEngine,
        runtime: PiRuntimeService,
        onOpenThread: @escaping @MainActor (String) -> Void = { _ in },
        loadAgent: (@Sendable (String) async throws -> AgentRecord)? = nil,
        saveAgentModel: (@Sendable (String, AgentSettings.ModelUse, AgentSettings.ModelChoice, AgentSettings.ModelChoice) async throws -> Void)? =
            nil,
        saveSmartRouting: (@Sendable (String, Bool) async throws -> Void)? = nil,
        saveLanguage: (@Sendable (String, String?) async throws -> Void)? = nil,
        saveWorkerApprovalMethod: (@Sendable (String, ChatApprovalMethod) async throws -> Void)? = nil,
        saveWorkerDeniedTools: (@Sendable (String, [String]) async throws -> Void)? = nil,
        saveSoulFile: (@Sendable (String, String) async throws -> Void)? = nil,
        loadTasks: (@Sendable (String, Int) async throws -> TaskPage)? = nil,
        loadConnectorSettings: (@Sendable () async -> (settings: AgentMCPSettings, providers: [AgentMCPProvider]))? = nil
    ) {
        self.onOpenThread = onOpenThread
        self.service = service
        self.runtime = runtime
        self.loadAgent = loadAgent ?? { try await service.agent($0) }
        self.saveAgentModel = saveAgentModel ?? {
            try await service.orchestrator.setAgentModel($0, use: $1, model: $2.model, effort: $2.effort, expected: $3)
        }
        self.saveSmartRouting = saveSmartRouting ?? {
            try await service.orchestrator.setAgentSmartRouting($0, $1)
        }
        self.saveLanguage = saveLanguage ?? {
            try await service.orchestrator.setAgentLanguage($0, $1)
        }
        self.saveWorkerApprovalMethod = saveWorkerApprovalMethod ?? {
            try await service.orchestrator.setAgentWorkerApprovalMethod($0, $1)
        }
        self.saveWorkerDeniedTools = saveWorkerDeniedTools ?? {
            try await service.orchestrator.setAgentWorkerDeniedTools($0, $1)
        }
        self.saveSoulFile = saveSoulFile ?? {
            try await service.orchestrator.saveBotSoul($0, $1)
        }
        self.loadTasks = loadTasks ?? {
            try await service.orchestrator.loadBotTasks($0, limit: $1)
        }
        self.loadConnectorSettings = loadConnectorSettings ?? {
            await service.orchestrator.loadBotConnectors()
        }
    }

    let loadAgent: @Sendable (String) async throws -> AgentRecord
    let saveAgentModel: @Sendable (String, AgentSettings.ModelUse, AgentSettings.ModelChoice, AgentSettings.ModelChoice) async throws -> Void
    let saveSmartRouting: @Sendable (String, Bool) async throws -> Void
    let saveLanguage: @Sendable (String, String?) async throws -> Void
    let saveWorkerApprovalMethod: @Sendable (String, ChatApprovalMethod) async throws -> Void
    let saveWorkerDeniedTools: @Sendable (String, [String]) async throws -> Void
    var settingsRevision = 0
    var pendingSettingsSaves = 0
    var modelSettings = AgentSettings()
    private var taskGeneration = 0
    /// Distinguishes selection lifetimes, including leaving an agent and returning before work completes.
    var agentGeneration = 0
    private var finishedTaskLimit = taskPage
    private let loadTasks: @Sendable (String, Int) async throws -> TaskPage
    let loadConnectorSettings: @Sendable () async -> (settings: AgentMCPSettings, providers: [AgentMCPProvider])
    let saveSoulFile: @Sendable (String, String) async throws -> Void

    private func reset(for _: String?) {
        agentGeneration += 1
        areSettingsLoaded = false
        modelSettings = AgentSettings()
        pendingSettingsSaves = 0
        settingsRevision += 1
        taskGeneration += 1
        isBusy = false
        isSavingSoul = false
        isLoadingFinishedTasks = false
        finishedTaskLimit = Self.taskPage
        itemLimit = Self.inboxPage
        hasMoreItems = false
        (sources, events, timers, items, taskThreads, answers) = ([], [], [], [], [:], [:])
        (activeTasks, finishedTasks, hasMoreFinishedTasks) = ([], [], false)
        (soul, language, soulDraft, draft, error) = ("", "", nil, nil, nil)
        (intakeModel, intakeEffort, unattendedModel, unattendedEffort) = ("", "", "", "")
        smartRouting = true
        workerApprovalMethod = .autoReview
        workerDeniedTools = []
    }

    /// A model and its effort are one choice: following the default clears the effort, and a model takes its own default
    /// effort when the saved one is not among its levels.
    package func loadMoreFinishedTasks() async {
        guard !isLoadingFinishedTasks, !finishedTasks.isEmpty else { return }
        let generation = agentGeneration
        isLoadingFinishedTasks = true
        defer { if generation == agentGeneration { isLoadingFinishedTasks = false } }
        let previousLimit = finishedTaskLimit
        finishedTaskLimit = max(finishedTaskLimit, finishedTasks.count) + Self.taskPage
        do {
            try await refreshTasks()
        } catch {
            guard generation == agentGeneration else { return }
            finishedTaskLimit = previousLimit
            self.error = error.localizedDescription
        }
    }

    /// Every request reads the entire visible range, so newer refreshes preserve pending pagination and saved changes.
    package func refreshTasks() async throws {
        guard let agentID, !Task.isCancelled else { return }
        taskGeneration += 1
        let generation = taskGeneration
        let limit = max(finishedTaskLimit, finishedTasks.count)
        let tasks: TaskPage
        do {
            tasks = try await loadTasks(agentID, limit)
        } catch {
            guard generation == taskGeneration, !Task.isCancelled else { return }
            throw error
        }
        guard generation == taskGeneration, !Task.isCancelled else { return }
        activeTasks = tasks.active
        finishedTasks = tasks.finished
        hasMoreFinishedTasks = tasks.finished.count == limit
    }

    /// Answers the revision on screen; when the Item changed meanwhile, nothing is applied and the list reloads.
    package func answer(_ item: AgentItemRecord, with text: String) async {
        let generation = agentGeneration
        await perform { inbox in _ = try inbox.answer(itemID: item.id, revision: item.revision, answer: text) }
        guard generation == agentGeneration else { return }
        answers[item.id] = nil
    }

    /// The user ends a Task; its thread moves to Settled, at once or when its running work ends.
    package func finish(_ task: AgentTaskRecord) async {
        await perform { inbox in try inbox.finishTask(taskID: task.id, status: "done") }
    }

    package func dismiss(_ item: AgentItemRecord) async {
        await perform { inbox in _ = try inbox.dismiss(itemID: item.id, revision: item.revision) }
    }

    package func refresh() async {
        guard let agentID else { return }
        let generation = agentGeneration
        do {
            try await refreshSettings()
            guard generation == agentGeneration else { return }
            let loaded = try await service.orchestrator.loadAlwaysOnSettings(agentID)
            // The window may have moved to another agent while this one loaded.
            guard generation == agentGeneration else { return }
            sources = loaded.sources
            events = loaded.events
            timers = loaded.timers
            paused = loaded.paused
            scheduleStatuses = loaded.scheduleStatuses
            try await refreshTasks()
            guard generation == agentGeneration else { return }
            if soulDraft == nil {
                let soul = try await service.orchestrator.loadBotSoul(agentID)
                guard generation == agentGeneration else { return }
                self.soul = soul
            }
            let models = await (try? runtime.models(forceRefresh: false))?.filter { !$0.hidden } ?? []
            guard generation == agentGeneration else { return }
            self.models = models
            await refreshConnectors()
        } catch {
            guard generation == agentGeneration else { return }
            self.error = error.localizedDescription
        }
    }

    /// The Items come only from here, so a slower periodic read can never put back an Item already answered. GRDB
    /// fetches off MainActor after each commit to the inbox or the Tasks; runs until cancelled or another agent is shown.
    package func observeInbox(in inbox: AgentInboxService) async {
        guard let agentID else { return }
        let generation = agentGeneration
        let limit = itemLimit
        do {
            for try await snapshot in inbox.panelChanges(agentID: agentID, limit: limit + 1) {
                guard generation == agentGeneration, limit == itemLimit, !Task.isCancelled else { return }
                let visibleItems = Array(snapshot.items.prefix(limit))
                if items != visibleItems { items = visibleItems }
                if taskThreads != snapshot.taskThreads { taskThreads = snapshot.taskThreads }
                hasMoreItems = snapshot.items.count > limit
            }
        } catch {
            guard generation == agentGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    package func loadMoreItems() {
        itemLimit += Self.inboxPage
    }

    /// Task invalidations coalesce while pages load without holding up the independent Item stream.
    package func observeTasks(in inbox: AgentInboxService) async {
        guard agentID != nil else { return }
        let generation = agentGeneration
        do {
            for try await _ in inbox.taskChanges() {
                guard generation == agentGeneration, !Task.isCancelled else { return }
                do { try await refreshTasks() } catch {
                    guard generation == agentGeneration, !Task.isCancelled else { return }
                    self.error = error.localizedDescription
                }
            }
        } catch {
            guard generation == agentGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

}
