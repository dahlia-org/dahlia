import Foundation
import GRDB
import Observation

@MainActor
@Observable
final class ChatCoordinator {
    private(set) var sessions: [ChatSessionID: ChatSessionModel] = [:]
    private(set) var runtimeStates: [ChatRuntimeState] = []
    @ObservationIgnored private var threadStates: [String: ChatRuntimeState] = [:]
    @ObservationIgnored private var runtimeTask: Task<Void, Never>?
    private(set) var history: [ChatThreadSummary] = []
    private(set) var historyCursor: String?
    private(set) var isLoadingHistory = false
    private(set) var historyError: String?
    /// The Settled shelf: threads the user put away as done for now. Loaded on refresh, paged on demand.
    private(set) var settledHistory: [ChatThreadSummary] = []
    private(set) var settledCursor: String?
    private(set) var isLoadingSettled = false
    /// The sections' sizes in the database, beyond the loaded pages.
    private(set) var activeCount = 0
    private(set) var settledCount = 0
    /// Set once when the docked chat's new thread finishes a turn without being listed. The coordinator does not refresh
    /// for the docked session, so a visible history list refreshes while this is set. Any refresh clears it when it starts,
    /// so a failed or still-missing result stays as it is instead of retriggering.
    private(set) var isHistoryStale = false
    private(set) var detachedSessionIDs: Set<ChatSessionID> = []
    private(set) var dockedSessionID: ChatSessionID
    /// Whether the user keeps the side panel open. The full-screen chat hides the panel without changing this, so leaving it
    /// shows the panel as it was.
    var isDockedVisible = false
    /// Whether the docked chat shows its history list. A docked chat that replaces the shown one closes it.
    var showsHistory = false

    @ObservationIgnored private let service: any ChatServicing
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let contextProvider: ChatContextProvider
    @ObservationIgnored private var historyGeneration = 0
    @ObservationIgnored private var contextWorkspaceID: UUID?
    /// Chats returned from windows keep unfinished composer work reachable through history.
    @ObservationIgnored private var reattachedSessionIDs: Set<ChatSessionID> = []

    init(
        service: any ChatServicing = PiChatService.shared,
        settings: AppSettings = .shared
    ) {
        self.service = service
        self.settings = settings
        contextWorkspaceID = settings.currentWorkspace?.id
        let contextProvider = ChatContextProvider()
        self.contextProvider = contextProvider
        let session = ChatSessionModel(
            service: service,
            settings: settings,
            contextProvider: contextProvider
        )
        dockedSessionID = session.id
        sessions[session.id] = session
        configureSessionHandlers(for: session)
        runtimeTask = Task { [weak self, service] in
            let stream = await service.observeThreads()
            for await states in stream {
                guard let self else { return }
                await follow(states)
            }
        }
    }

    /// Only the thread whose run changed follows it; other views and their loaded history stay as they are.
    private func follow(_ states: [ChatRuntimeState]) async {
        let account = states.filter { $0.accountID == dockedSession.accountID }
        runtimeStates = account.filter { $0.status != "settled" }
        let previous = threadStates
        let current = Dictionary(account.map { ($0.threadID, $0) }, uniquingKeysWith: { first, _ in first })
        threadStates = current
        let changed = Set(previous.keys).union(current.keys).filter {
            previous[$0]?.turnID != current[$0]?.turnID || previous[$0]?.status != current[$0]?.status
        }
        for session in sessions.values {
            guard let threadID = session.backendThreadID, changed.contains(threadID) else { continue }
            session.runtimeState = current[threadID]
            await session.synchronizeThread()
        }
        let isNewThread = changed.contains { id in current[id] != nil && !history.contains { $0.id == id } }
        let settledThread = changed.contains { current[$0]?.status == "settled" }
        if settledThread || (isNewThread && (showsHistory || isDockedVisible)) { await refreshHistory() }
    }

    deinit { runtimeTask?.cancel() }

    var dockedSession: ChatSessionModel {
        guard let session = sessions[dockedSessionID] else {
            preconditionFailure("Docked chat session must always exist")
        }
        return session
    }

    func session(for id: ChatSessionID) -> ChatSessionModel? {
        sessions[id]
    }

    var dockedLocation: MainWindowLocation {
        if let threadID = dockedSession.backendThreadID {
            return .chatThread(accountID: dockedSession.accountID, threadID: threadID)
        }
        return .chat
    }

    func relatedThreads(parentID: String) async throws -> [ChatThreadSummary] {
        try await service.relatedThreads(parentThreadID: parentID)
    }

    func stopThread(_ threadID: String) async {
        let matchingSessions = sessions.values.filter {
            $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID
        }
        let hasActiveSession = matchingSessions.contains { $0.isGenerating }
        for session in matchingSessions {
            session.stop()
        }
        if !hasActiveSession {
            await service.interruptActiveTurn(threadID: threadID, turnID: nil)
        }
    }

    func decideRelatedApproval(_ state: ChatRuntimeState, id: String, decision: ChatApprovalDecision) async throws {
        guard state.accountID == dockedSession.accountID else { return }
        try await service.decideApproval(turnID: state.turnID, id: id, decision: decision)
    }

    func activity(for threadID: String) -> ChatThreadActivity? {
        if let state = runtimeStates.first(where: { $0.threadID == threadID }) {
            if state.status == "queued" { return .queued }
            return state.approvals.isEmpty ? .running : .waitingForUser
        }
        guard let session = sessions.values.first(where: {
            $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID
        }) else { return nil }
        if session.pendingUserInput != nil || session.pendingApproval != nil {
            return .waitingForUser
        }
        return session.hasPendingGenerationWork ? .running : nil
    }

    func ensureDetachedSession(id: ChatSessionID) {
        if sessions[id] == nil {
            sessions[id] = makeSession(id: id)
        }
        detachedSessionIDs.insert(id)
    }

    func showDocked() {
        isDockedVisible = true
        Task { await dockedSession.prepare() }
        Task { await refreshHistory() }
    }

    /// Keeps the chat, its history, and any generation across Workspaces; only the screen context follows.
    func activateWorkspace(_ workspace: WorkspaceRecord) {
        guard contextWorkspaceID != workspace.id else { return }
        contextProvider.update(workspaceID: workspace.id, meetingID: nil, projectID: nil, draftMeeting: nil, dbQueue: nil)
        contextWorkspaceID = workspace.id
    }

    func hideDocked() {
        isDockedVisible = false
    }

    func enterFullScreen(workspaceID: UUID?) {
        contextProvider.update(
            workspaceID: workspaceID,
            meetingID: nil,
            projectID: nil,
            draftMeeting: nil,
            dbQueue: nil
        )
    }

    /// `showDockedSidebar` opens the side panel; without it, the panel stays as it is.
    func newDockedChat(showDockedSidebar: Bool = true) {
        let session = makeSession()
        replaceDockedSession(with: session, isVisible: showDockedSidebar || isDockedVisible)
        Task { await session.prepare() }
        Task { await refreshHistory() }
    }

    /// Returns a prior chat with unfinished work for the caller to show in a separate window.
    func restoreLiveSession(threadID: String) -> (session: ChatSessionModel, previous: ChatSessionID?) {
        if let session = sessions.values.first(where: { $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID }) {
            return (session, showLiveSession(session.id))
        }
        let session = makeSession(backendThreadID: threadID)
        sessions[session.id] = session
        let previous = showLiveSession(session.id)
        Task { await restoreSession(session) }
        return (session, previous)
    }

    /// Returns a prior chat with unfinished work for the caller to show in a separate window.
    func showLiveSession(_ id: ChatSessionID) -> ChatSessionID? {
        guard let session = sessions[id] else { return nil }
        guard id != dockedSessionID else {
            showDocked()
            return nil
        }
        let previous = dockedSession
        let preserve = previous.hasComposerContent || previous.pendingImagePreparationCount > 0
            || !previous.pendingManualInputs.isEmpty || previous.hasPendingGenerationWork
        if preserve { detachedSessionIDs.insert(previous.id) }
        if detachedSessionIDs.remove(id) != nil { reattachedSessionIDs.insert(id) }
        replaceDockedSession(with: session, isVisible: true)
        return preserve ? previous.id : nil
    }

    /// Returns a prior chat with unfinished work for the caller to show in a separate window.
    func sendInNewDockedChat(
        _ prompt: String,
        meetingTarget: ChatMeetingTarget? = nil,
        showDockedSidebar: Bool = true
    ) -> ChatSessionID? {
        let previousID = detachDockedSessionWithUnfinishedWork()
        newDockedChat(showDockedSidebar: showDockedSidebar)
        let session = dockedSession
        // Submit now, before models load (the composer also allows this), so the context is the meeting selected at the click.
        session.submit(prompt, meetingTarget: meetingTarget)
        if session.isGenerating { session.usageTelemetryReporter(.aiChatPromptSubmitted) }
        return previousID
    }

    func popOutDocked() -> ChatSessionID {
        let id = dockedSessionID
        detachedSessionIDs.insert(id)
        let replacement = makeSession()
        replaceDockedSession(with: replacement, isVisible: false)
        return id
    }

    func detachedWindowClosed(sessionID: ChatSessionID) {
        guard detachedSessionIDs.remove(sessionID) != nil else { return }
        reattachedSessionIDs.remove(sessionID)
        removeSessionIfUnused(sessionID)
    }

    func newDetachedChat() -> ChatSessionID {
        let session = makeSession()
        sessions[session.id] = session
        detachedSessionIDs.insert(session.id)
        Task { await session.prepare() }
        return session.id
    }

    func newDetachedChat(replacing sessionID: ChatSessionID) -> ChatSessionID {
        let replacementID = newDetachedChat()
        detachedWindowClosed(sessionID: sessionID)
        return replacementID
    }

    /// The detached window's session already showing `threadID`, if any; opening that thread brings its window forward.
    func detachedSessionID(showingThread threadID: String) -> ChatSessionID? {
        let accountID = dockedSession.accountID
        return sessions.values.first {
            $0.backendThreadID == threadID && $0.accountID == accountID && detachedSessionIDs.contains($0.id)
        }?.id
    }

    func canRestoreThread(id: String, accountID: String) async -> Bool {
        guard dockedSession.accountID == accountID else { return false }
        do {
            _ = try await service.loadThread(id: id)
            return dockedSession.accountID == accountID
        } catch {
            return false
        }
    }

    func openHistoryThread(
        _ thread: ChatThreadSummary,
        showDockedSidebar: Bool = true,
        reattachDetachedSession: Bool = false,
        onDisplacedSession: (@MainActor (ChatSessionID) -> Void)? = nil
    ) async -> ChatSessionID {
        let accountID = dockedSession.accountID
        // Select synchronously before awaiting I/O so an older open cannot replace a newer selection.
        if let existing = sessions.values.first(where: {
            $0.backendThreadID == thread.id && $0.accountID == accountID
        }) {
            if reattachDetachedSession, detachedSessionIDs.remove(existing.id) != nil {
                reattachedSessionIDs.insert(existing.id)
            }
            if !detachedSessionIDs.contains(existing.id) {
                replaceDockedSession(with: existing, isVisible: showDockedSidebar || isDockedVisible, onDisplacedSession: onDisplacedSession)
            }
            await existing.synchronizeThread()
            await markThreadSeen(in: existing)
            return existing.id
        }

        let session = makeSession(
            backendThreadID: thread.id,
            title: thread.title
        )
        replaceDockedSession(with: session, isVisible: showDockedSidebar || isDockedVisible, onDisplacedSession: onDisplacedSession)
        await restoreSession(session)
        return session.id
    }

    func openHistoryThreadInDetachedWindow(_ thread: ChatThreadSummary) async -> ChatSessionID {
        let id = selectHistoryThreadInDetachedWindow(thread)
        guard let session = sessions[id] else { return id }
        if session.needsRestore {
            await restoreSession(session)
        } else {
            await session.synchronizeThread()
            await markThreadSeen(in: session)
        }
        return id
    }

    /// The window adopts the selected session before its ChatView starts loading it.
    func selectHistoryThreadInDetachedWindow(_ thread: ChatThreadSummary) -> ChatSessionID {
        let accountID = dockedSession.accountID
        if let existing = sessions.values.first(where: {
            $0.backendThreadID == thread.id && $0.accountID == accountID
        }) {
            if existing.id == dockedSessionID {
                detachedSessionIDs.insert(existing.id)
                let replacement = makeSession()
                replaceDockedSession(with: replacement, isVisible: false)
            } else {
                detachedSessionIDs.insert(existing.id)
            }
            return existing.id
        }

        let session = makeSession(
            backendThreadID: thread.id,
            title: thread.title
        )
        sessions[session.id] = session
        detachedSessionIDs.insert(session.id)
        return session.id
    }

    func restoreSession(_ session: ChatSessionModel) async {
        await session.restore()
        await markThreadSeen(in: session)
    }

    private func markThreadSeen(in session: ChatSessionModel) async {
        guard let threadID = session.backendThreadID, let seq = session.lastLoadedItemSeq, session.isBoundToCurrentAccount,
              !session.needsRestore, !session.isRestoring, session.errorMessage == nil,
              session.accountID == dockedSession.accountID else { return }
        let accountID = session.accountID
        do {
            try await service.markThreadSeen(id: threadID, through: seq)
            guard dockedSession.accountID == accountID,
                  let index = history.firstIndex(where: { $0.id == threadID }),
                  let latestSeq = history[index].lastItemSeq, latestSeq <= seq else { return }
            history[index].isUnread = false
        } catch {
            if dockedSession.accountID == accountID { historyError = error.localizedDescription }
        }
    }

    func updateCurrentContext(
        workspaceID: UUID?,
        meetingID: UUID?,
        projectID: UUID? = nil,
        draftMeeting: DraftMeeting?,
        dbQueue: (any DatabaseWriter)?
    ) {
        contextProvider.update(
            workspaceID: workspaceID,
            meetingID: meetingID,
            projectID: projectID,
            draftMeeting: draftMeeting,
            dbQueue: dbQueue
        )
    }

    /// Observe only shelf changes; streamed text and title updates do not invalidate the loaded pages.
    func observeSettledThreads(in dbQueue: any DatabaseWriter) async {
        let accountID = dockedSession.accountID
        let observation = ValueObservation.tracking { db in
            let counts = try ChatThreadStore.threadCounts(accountID: accountID, in: db)
            let revision = try Int64.fetchOne(db, sql: "SELECT revision FROM chat_settled_state WHERE id=1") ?? 0
            return (active: counts.active, settled: counts.settled, revision: revision)
        }
        var previousRevision: Int64?
        do {
            for try await counts in observation.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)) {
                guard !Task.isCancelled, dockedSession.accountID == accountID else { return }
                if previousRevision != counts.revision {
                    previousRevision = counts.revision
                    await refreshHistory()
                } else {
                    (activeCount, settledCount) = (counts.active, counts.settled)
                }
            }
        } catch {
            if !Task.isCancelled { historyError = error.localizedDescription }
        }
    }

    func refreshHistory() async {
        isHistoryStale = false
        historyGeneration += 1
        let generation = historyGeneration
        history = []
        historyCursor = nil
        isLoadingHistory = false
        settledHistory = []
        settledCursor = nil
        isLoadingSettled = false
        await loadMoreHistory(generation: generation)
        await loadMoreSettled(generation: generation)
    }

    func loadMoreSettled() async {
        await loadMoreSettled(generation: historyGeneration)
    }

    private func loadMoreSettled(generation: Int) async {
        guard generation == historyGeneration, !isLoadingSettled, dockedSession.isBoundToCurrentAccount else { return }
        isLoadingSettled = true
        defer {
            if generation == historyGeneration { isLoadingSettled = false }
        }
        let accountID = dockedSession.accountID
        do {
            let page = try await service.listSettledThreads(cursor: settledCursor)
            let counts = try await service.threadCounts()
            guard generation == historyGeneration, dockedSession.isBoundToCurrentAccount,
                  dockedSession.accountID == accountID else { return }
            settledHistory += page.threads.filter { item in !settledHistory.contains { $0.id == item.id } }
            settledCursor = page.nextCursor
            (activeCount, settledCount) = counts
        } catch {
            if generation == historyGeneration, !(error is CancellationError) { historyError = error.localizedDescription }
        }
    }

    func setSettled(_ threads: [ChatThreadSummary], _ settled: Bool) async {
        var busyCount = 0
        do {
            for thread in threads {
                do {
                    try await service.setThreadSettled(id: thread.id, settled: settled)
                } catch ChatThreadStore.SettleError.threadBusy {
                    busyCount += 1
                }
            }
            await refreshHistory()
            if busyCount > 0, busyCount == threads.count, historyError == nil {
                historyError = L10n.chatCannotSettleActiveThread
            }
        } catch {
            await refreshHistory()
            historyError = error.localizedDescription
        }
    }

    func loadMoreHistory() async {
        await loadMoreHistory(generation: historyGeneration)
    }

    private func loadMoreHistory(generation: Int) async {
        guard !isLoadingHistory else { return }
        isLoadingHistory = true
        historyError = nil
        defer {
            if generation == historyGeneration {
                isLoadingHistory = false
            }
        }
        do {
            guard dockedSession.isBoundToCurrentAccount else { return }
            let accountID = dockedSession.accountID
            let page = try await service.listThreads(cursor: historyCursor)
            guard generation == historyGeneration,
                  dockedSession.isBoundToCurrentAccount,
                  dockedSession.accountID == accountID else { return }
            history.append(contentsOf: page.threads.filter { item in
                !history.contains(where: { $0.id == item.id })
            })
            history = ChatThreadSummary.treeOrder(history)
            historyCursor = page.nextCursor
        } catch {
            // A refresh cancelled while Pi was still starting is not a failure; the next refresh loads the list.
            guard generation == historyGeneration, !(error is CancellationError) else { return }
            historyError = error.localizedDescription
        }
    }

    @discardableResult
    private func removeSessionIfUnused(
        _ id: ChatSessionID,
        preservesGeneratingSession: Bool = true
    ) -> Bool {
        guard id != dockedSessionID,
              !detachedSessionIDs.contains(id),
              let session = sessions[id],
              !reattachedSessionIDs.contains(id)
              || (!session.hasComposerContent && session.pendingImagePreparationCount == 0),
              !preservesGeneratingSession || (!session.hasPendingGenerationWork && !session.hasRecoverablePendingInputs)
        else { return false }
        sessions.removeValue(forKey: id)
        reattachedSessionIDs.remove(id)
        session.release()

        return true
    }

    private func replaceDockedSession(
        with session: ChatSessionModel,
        isVisible: Bool,
        preservesGeneratingPreviousSession: Bool = true,
        onDisplacedSession: (@MainActor (ChatSessionID) -> Void)? = nil
    ) {
        let previousID = dockedSessionID
        let displacedID = previousID != session.id && onDisplacedSession != nil ? detachDockedSessionWithUnfinishedWork() : nil
        sessions[session.id] = session
        dockedSessionID = session.id
        isDockedVisible = isVisible
        showsHistory = false
        removeSessionIfUnused(
            previousID,
            preservesGeneratingSession: preservesGeneratingPreviousSession
        )
        if let displacedID { onDisplacedSession?(displacedID) }
    }

    /// Retain unfinished work only when the caller can expose its session in another window.
    private func detachDockedSessionWithUnfinishedWork() -> ChatSessionID? {
        let previous = dockedSession
        guard previous.hasComposerContent || previous.pendingImagePreparationCount > 0
            || !previous.pendingManualInputs.isEmpty || previous.hasPendingGenerationWork else { return nil }
        detachedSessionIDs.insert(previous.id)
        return previous.id
    }

    private func makeSession(
        id: ChatSessionID = ChatSessionID(),
        backendThreadID: String? = nil,
        title: String = ""
    ) -> ChatSessionModel {
        let session = ChatSessionModel(
            id: id,
            backendThreadID: backendThreadID,
            title: title,
            service: service,
            settings: settings,
            contextProvider: contextProvider
        )
        session.runtimeState = backendThreadID.flatMap { threadStates[$0] }
        configureSessionHandlers(for: session)
        return session
    }

    private func configureSessionHandlers(for session: ChatSessionModel) {

        session.setThreadDidStartHandler { [weak self, weak session] in
            guard let self, let session, session.id != self.dockedSessionID else { return }
            Task { await self.refreshHistory() }
        }
        session.setGenerationCompletionHandler { [weak self, weak session] in
            guard let self, let session else { return }
            // Pi saves a new thread only after its first reply, so this is when the docked chat's thread becomes listable.
            if session.id == self.dockedSessionID, session.didStartBackendThread,
               let threadID = session.backendThreadID, !self.history.contains(where: { $0.id == threadID }) {
                self.isHistoryStale = true
            }
            guard self.removeSessionIfUnused(session.id) else { return }
            Task { await self.refreshHistory() }
        }
    }

}
