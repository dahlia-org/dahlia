import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class ChatCoordinator {
    package internal(set) var sessions: [ChatSessionID: ChatSessionController] = [:]
    package private(set) var runtimeStates: [ChatRuntimeState] = []
    @ObservationIgnored private var threadStates: [String: ChatRuntimeState] = [:]
    @ObservationIgnored private var runtimeTask: Task<Void, Never>?
    package internal(set) var history: [ChatThreadSummary] = []
    package internal(set) var historyCursor: String?
    package internal(set) var isLoadingHistory = false
    package internal(set) var historyError: String?
    /// The Settled shelf: threads the user put away as done for now. Loaded on refresh, paged on demand.
    package internal(set) var settledHistory: [ChatThreadSummary] = []
    package internal(set) var settledCursor: String?
    package internal(set) var isLoadingSettled = false
    /// The sections' sizes in the database, beyond the loaded pages.
    package internal(set) var activeCount = 0
    package internal(set) var settledCount = 0
    /// Set once when the docked chat's new thread finishes a turn without being listed. The coordinator does not refresh
    /// for the docked session, so a visible history list refreshes while this is set. Any refresh clears it when it starts,
    /// so a failed or still-missing result stays as it is instead of retriggering.
    package internal(set) var isHistoryStale = false
    package internal(set) var detachedSessionIDs: Set<ChatSessionID> = []
    package internal(set) var dockedSessionID: ChatSessionID
    /// Whether the user keeps the side panel open. The full-screen chat hides the panel without changing this, so leaving it
    /// shows the panel as it was.
    package var isDockedVisible = false
    /// Whether the docked chat shows its history list. A docked chat that replaces the shown one closes it.
    package var showsHistory = false

    @ObservationIgnored let service: any ChatServicing
    @ObservationIgnored private let onThreadBound: @MainActor (String, ChatSessionID, String) -> Void
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let contextProvider: ChatContextProvider
    @ObservationIgnored var historyGeneration = 0
    @ObservationIgnored private var contextWorkspaceID: UUID?
    /// Sessions displaced by navigation keep unfinished work without opening another window.
    @ObservationIgnored var preservedSessionIDs: Set<ChatSessionID> = []

    package init(
        service: any ChatServicing,
        settings: AppSettings = AppSettings(),
        onThreadBound: @escaping @MainActor (String, ChatSessionID, String) -> Void = { _, _, _ in }
    ) {
        self.service = service
        self.settings = settings
        self.onThreadBound = onThreadBound
        contextWorkspaceID = settings.currentWorkspace?.id
        let contextProvider = ChatContextProvider()
        self.contextProvider = contextProvider
        let session = ChatSessionController(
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
            session.turnControl.runtimeState = current[threadID]
            await session.synchronizeThread()
        }
        let isNewThread = changed.contains { id in current[id] != nil && !history.contains { $0.id == id } }
        let settledThread = changed.contains { current[$0]?.status == "settled" }
        if settledThread || (isNewThread && (showsHistory || isDockedVisible)) { await refreshHistory() }
    }

    deinit { runtimeTask?.cancel() }

    package var dockedSession: ChatSessionController {
        guard let session = sessions[dockedSessionID] else {
            preconditionFailure("Docked chat session must always exist")
        }
        return session
    }

    package func session(for id: ChatSessionID) -> ChatSessionController? {
        sessions[id]
    }

    package var dockedLocation: MainWindowLocation {
        if let threadID = dockedSession.backendThreadID {
            return .chatThread(accountID: dockedSession.accountID, threadID: threadID)
        }
        return .chatDraft(accountID: dockedSession.accountID, sessionID: dockedSessionID)
    }

    package func relatedThreads(parentID: String) async throws -> [ChatThreadSummary] {
        try await service.relatedThreads(parentThreadID: parentID)
    }

    package func stopThread(_ threadID: String) async {
        let matchingSessions = sessions.values.filter {
            $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID
        }
        let hasActiveSession = matchingSessions.contains { $0.turnControl.isGenerating }
        for session in matchingSessions {
            session.stop()
        }
        if !hasActiveSession {
            await service.interruptActiveTurn(threadID: threadID, turnID: nil)
        }
    }

    package func decideRelatedApproval(_ state: ChatRuntimeState, id: String, decision: ChatApprovalDecision) async throws {
        guard state.accountID == dockedSession.accountID else { return }
        try await service.decideApproval(turnID: state.turnID, id: id, decision: decision)
    }

    package func activity(for threadID: String) -> ChatThreadActivity? {
        if let state = runtimeStates.first(where: { $0.threadID == threadID }) {
            if state.status == "queued" { return .queued }
            return state.approvals.isEmpty ? .running : .waitingForUser
        }
        guard let session = sessions.values.first(where: {
            $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID
        }) else { return nil }
        if session.approval.pendingUserInput != nil || session.approval.pendingApproval != nil {
            return .waitingForUser
        }
        return session.hasPendingGenerationWork ? .running : nil
    }

    package func ensureDetachedSession(id: ChatSessionID) {
        if sessions[id] == nil {
            sessions[id] = makeSession(id: id)
        }
        detachedSessionIDs.insert(id)
    }

    package func showDocked() {
        isDockedVisible = true
        Task { await dockedSession.prepare() }
        Task { await refreshHistory() }
    }

    /// Keeps the chat, its history, and any generation across Workspaces; only the screen context follows.
    package func activateWorkspace(_ workspace: WorkspaceRecord) {
        guard contextWorkspaceID != workspace.id else { return }
        contextProvider.update(workspaceID: workspace.id, meetingID: nil, projectID: nil, draftMeeting: nil, dbQueue: nil)
        contextWorkspaceID = workspace.id
    }

    package func hideDocked() {
        isDockedVisible = false
    }

    package func enterFullScreen(workspaceID: UUID?) {
        contextProvider.update(
            workspaceID: workspaceID,
            meetingID: nil,
            projectID: nil,
            draftMeeting: nil,
            dbQueue: nil
        )
    }

    /// `showDockedSidebar` opens the side panel; without it, the panel stays as it is.
    package func newDockedChat(showDockedSidebar: Bool = true) {
        let session = makeSession()
        replaceDockedSession(with: session, isVisible: showDockedSidebar || isDockedVisible)
        Task { await session.prepare() }
        Task { await refreshHistory() }
    }

    package func restoreLiveSession(threadID: String) -> ChatSessionController {
        if let session = sessions.values.first(where: { $0.backendThreadID == threadID && $0.accountID == dockedSession.accountID }) {
            showLiveSession(session.id)
            return session
        }
        let session = makeSession(backendThreadID: threadID)
        sessions[session.id] = session
        showLiveSession(session.id)
        Task { await restoreSession(session) }
        return session
    }

    package func showLiveSession(_ id: ChatSessionID, showDockedSidebar: Bool = true) {
        guard let session = sessions[id] else { return }
        guard id != dockedSessionID else {
            if showDockedSidebar { showDocked() }
            return
        }
        if detachedSessionIDs.remove(id) != nil { preservedSessionIDs.insert(id) }
        replaceDockedSession(with: session, isVisible: showDockedSidebar || isDockedVisible)
    }

    package func sendInNewDockedChat(
        _ prompt: String,
        meetingTarget: ChatMeetingTarget? = nil,
        showDockedSidebar: Bool = true
    ) {
        newDockedChat(showDockedSidebar: showDockedSidebar)
        let session = dockedSession
        // Submit before models load so the context is the meeting selected at the click.
        session.submit(prompt, meetingTarget: meetingTarget)
        if session.turnControl.isGenerating { session.usageTelemetryReporter(.aiChatPromptSubmitted) }
    }

    package var unstartedSessions: [ChatSessionController] {
        sessions.values.filter {
            $0.id != dockedSessionID && $0.accountID == dockedSession.accountID && $0.backendThreadID == nil
                && preservedSessionIDs.contains($0.id) && !detachedSessionIDs.contains($0.id)
        }.sorted { $0.id.rawValue.uuidString > $1.id.rawValue.uuidString }
    }

    package func popOutDocked() -> ChatSessionID {
        let id = dockedSessionID
        detachedSessionIDs.insert(id)
        let replacement = makeSession()
        replaceDockedSession(with: replacement, isVisible: false)
        return id
    }

    package func detachedWindowClosed(sessionID: ChatSessionID) {
        guard detachedSessionIDs.remove(sessionID) != nil else { return }
        preservedSessionIDs.remove(sessionID)
        removeSessionIfUnused(sessionID)
    }

    package func newDetachedChat() -> ChatSessionID {
        let session = makeSession()
        sessions[session.id] = session
        detachedSessionIDs.insert(session.id)
        Task { await session.prepare() }
        return session.id
    }

    package func newDetachedChat(replacing sessionID: ChatSessionID) -> ChatSessionID {
        let replacementID = newDetachedChat()
        detachedWindowClosed(sessionID: sessionID)
        return replacementID
    }

    /// The detached window's session already showing `threadID`, if any; opening that thread brings its window forward.
    package func detachedSessionID(showingThread threadID: String) -> ChatSessionID? {
        let accountID = dockedSession.accountID
        return sessions.values.first {
            $0.backendThreadID == threadID && $0.accountID == accountID && detachedSessionIDs.contains($0.id)
        }?.id
    }

    package func updateCurrentContext(
        workspaceID: UUID?,
        meetingID: UUID?,
        projectID: UUID? = nil,
        draftMeeting: DraftMeeting?,
        dbQueue: (any WriteDatabase)?
    ) {
        contextProvider.update(
            workspaceID: workspaceID,
            meetingID: meetingID,
            projectID: projectID,
            draftMeeting: draftMeeting,
            dbQueue: dbQueue
        )
    }

    @discardableResult
    private func removeSessionIfUnused(_ id: ChatSessionID) -> Bool {
        guard id != dockedSessionID,
              !detachedSessionIDs.contains(id),
              let session = sessions[id],
              !preservedSessionIDs.contains(id)
              || (!session.composer.hasComposerContent && session.composer.pendingImagePreparationCount == 0
                  && session.turnControl.pendingManualInputs.isEmpty && (session.errorMessage == nil || !session.hasRetryableSubmission)),
              !session.hasPendingGenerationWork, !session.hasRecoverablePendingInputs
        else { return false }
        sessions.removeValue(forKey: id)
        preservedSessionIDs.remove(id)
        session.release()

        return true
    }

    func replaceDockedSession(with session: ChatSessionController, isVisible: Bool) {
        let previousID = dockedSessionID
        if previousID != session.id { preservedSessionIDs.insert(previousID) }
        sessions[session.id] = session
        dockedSessionID = session.id
        isDockedVisible = isVisible
        showsHistory = false
        removeSessionIfUnused(previousID)
    }

    func makeSession(
        id: ChatSessionID = ChatSessionID(),
        backendThreadID: String? = nil,
        title: String = ""
    ) -> ChatSessionController {
        let session = ChatSessionController(
            id: id,
            backendThreadID: backendThreadID,
            title: title,
            service: service,
            settings: settings,
            contextProvider: contextProvider
        )
        session.turnControl.runtimeState = backendThreadID.flatMap { threadStates[$0] }
        configureSessionHandlers(for: session)
        return session
    }

    private func configureSessionHandlers(for session: ChatSessionController) {
        session.setBackendThreadDidBindHandler(for: .navigation) { [weak self, weak session] threadID in
            guard let self, let session else { return }
            onThreadBound(session.accountID, session.id, threadID)
        }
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
