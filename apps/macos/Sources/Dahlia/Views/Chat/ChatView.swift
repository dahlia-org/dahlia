import SwiftUI

struct ChatView: View {
    @Bindable var session: ChatSessionModel
    @Bindable var coordinator: ChatCoordinator
    let sidebarViewModel: SidebarViewModel
    let meetingReferences: [ChatMeetingReference]
    let meetingCatalogWorkspaceID: UUID?
    let isMeetingCatalogLoaded: Bool
    @Binding var showsHistory: Bool
    var configurationPresentation: Binding<Bool>?
    let onNewChat: () -> Void
    let onOpenHistory: (ChatThreadSummary) -> Void
    let onShowFullScreen: (() -> Void)?
    let reservesSidebarToggle: Bool
    let reservesWindowControls: Bool
    let headerLeadingInset: CGFloat
    let contentMaxWidth: CGFloat?
    /// The side panel leaves out the title and keeps a new chat's composer at the bottom, as in a conversation. Elsewhere a
    /// new chat centers its composer under a welcome.
    var isSidePanel = false
    /// The full-screen chat page starts new chats from the main sidebar instead of its header.
    var showsNewChatButton = true
    /// The agent whose thread this is: its conversation keeps the composer at the bottom even while empty.
    var agent: AgentRecord?

    @Environment(MainWindowNavigation.self) private var navigation
    @State private var dismissedIntegrationsSessionID: ChatSessionID?

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(
                title: session.displayTitle,
                showsHistory: showsHistory,
                hasConversation: !session.messages.isEmpty,
                onBack: hideHistory,
                onNewChat: startNewChat,
                onShowFullScreen: onShowFullScreen,
                reservesSidebarToggle: reservesSidebarToggle,
                reservesWindowControls: reservesWindowControls,
                leadingInset: headerLeadingInset,
                showsTitle: !isSidePanel || session.parentThread != nil || session.intakeContext != nil,
                showsNewChatButton: showsNewChatButton,
                parentTitle: session.parentThread.map {
                    ChatMeetingReference.displayText(for: $0.title.nilIfBlank ?? L10n.newChat, namesByID: session.meetingNamesByID)
                },
                onOpenParent: session.parentThread.map { parent in { openHistoryThread(parent) } },
                agent: agent ?? session.intakeContext?.agent,
                onOpenAgent: (agent ?? session.intakeContext?.agent).map { agent in
                    { NotificationCenter.default.post(name: AgentLearningSettings.openAgent, object: agent) }
                },
                intakeSourceName: session.intakeContext?.sourceName
            )
            .zIndex(1)

            GeometryReader { geometry in
                VStack(spacing: 0) {
                    if showsWelcome {
                        Spacer(minLength: 12)
                    }

                    if showsHistory {
                        ChatHistoryView(
                            threads: coordinator.history,
                            meetingNamesByID: session.meetingNamesByID,
                            hasMore: coordinator.historyCursor != nil,
                            isLoading: coordinator.isLoadingHistory,
                            contentMaxWidth: contentMaxWidth,
                            activityForThread: coordinator.activity(for:),
                            onNewChat: startNewChat,
                            onOpenThread: openHistoryThread,
                            onLoadMore: loadMoreHistory
                        )
                    } else if showsWelcome {
                        ChatWelcomeHeader(showsIcon: geometry.size.height >= 480)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 24)
                    } else if showsEmptyState {
                        // The side panel lists the shortcuts and recent chats above its bottom composer.
                        // An agent's thread starts empty.
                        Spacer(minLength: 12)
                        if session.isReadOnly {
                            readOnlyEmptyState
                        } else if agent == nil, session.canShowEditableEmptyState {
                            emptyState
                                .frame(maxHeight: geometry.size.height * 0.4)
                                .padding(.bottom, 12)
                        }
                    } else {
                        ChatConversationView(
                            conversationID: session.id,
                            messages: session.conversationMessages,
                            showsStandaloneThinking: session.showsStandaloneThinking,
                            meetingNamesByID: session.meetingNamesByID,
                            meetingReferencesByID: session.meetingReferencesByID,
                            contentMaxWidth: contentMaxWidth,
                            hasStoredEarlierMessages: session.earlierMessagesCursor != nil,
                            isLoadingEarlierMessages: session.isLoadingEarlierMessages,
                            canLoadEarlierMessages: !session.isGenerating && !session.isRestoring,
                            onLoadEarlierMessages: {
                                await session.loadEarlierMessages()
                                return session.conversationMessages
                            },
                            parentThreadID: session.backendThreadID,
                            currentRunID: session.runtimeState?.turnID,
                            agent: agent,
                            coordinator: coordinator,
                            onOpenThread: openHistoryThread,
                            meetingHoverCard: meetingHoverCard
                        )
                    }

                    if let errorMessage = session.errorMessage {
                        ChatErrorView(
                            message: errorMessage,
                            onRetry: session.hasRetryableSubmission ? session.retry : retryConnection,
                            onSkipAndContinue: session.canSkipFailedSubmission ? { session.skipFailedSubmissionAndResumeQueue() } : nil
                        )
                        .frame(maxWidth: contentMaxWidth ?? .infinity)
                    } else if let earlierMessagesError = session.earlierMessagesError {
                        ChatErrorView(message: earlierMessagesError, onRetry: {
                            Task { await session.loadEarlierMessages() }
                        })
                        .frame(maxWidth: contentMaxWidth ?? .infinity)
                    } else if let historyError = coordinator.historyError, showsHistory || (showsEmptyState && agent == nil) {
                        ChatErrorView(
                            message: historyError,
                            onRetry: retryHistory
                        )
                        .frame(maxWidth: contentMaxWidth ?? .infinity)
                    }

                    if !showsHistory {
                        // Keep one composer in the view tree, preserving focus and attachments when the first message is sent.
                        conversationControls
                            .frame(maxWidth: contentMaxWidth ?? .infinity)
                    }

                    if showsWelcome {
                        if dismissedIntegrationsSessionID != session.id {
                            ChatAppIntegrationsView(
                                onOpenSettings: { navigation.openSettings(category: .mcp) },
                                onDismiss: { dismissedIntegrationsSessionID = session.id }
                            )
                            .padding(.horizontal, ChatDesign.composerHorizontalPadding)
                            .padding(.bottom, 18)
                        }

                        emptyState
                            .frame(maxHeight: geometry.size.height * 0.28)

                        Spacer(minLength: 12)
                    }
                }
                .frame(maxWidth: showsWelcome ? (contentMaxWidth ?? .infinity) : .infinity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .coordinateSpace(name: ChatAddPanelLayout.coordinateSpaceName)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .scrollEdgeEffectHidden()
        .task(id: session.id) { await prepare() }
        .onReceive(NotificationCenter.default.publisher(for: PiRuntimeService.modelsDidChange).receive(on: RunLoop.main)) { _ in
            Task { await session.prepare(forceRefresh: true) }
        }
        .onChange(of: meetingReferences) {
            updateMeetingCatalog()
        }
        .onChange(of: meetingCatalogWorkspaceID) {
            updateMeetingCatalog()
        }
        .onChange(of: isMeetingCatalogLoaded) {
            updateMeetingCatalog()
        }
        .onChange(of: session.didStartBackendThread) { _, didStartBackendThread in
            guard showsHistory, didStartBackendThread else { return }
            Task { await coordinator.refreshHistory() }
        }
    }

    @ViewBuilder
    private var conversationControls: some View {
        if !session.pendingManualInputs.isEmpty {
            VStack(alignment: .trailing, spacing: 0) {
                HStack {
                    Spacer()
                    Label(session.isQueuePaused ? L10n.chatQueuePaused : L10n.chatQueue, systemImage: "clock")
                    if session.isQueuePaused {
                        Button(L10n.chatResumeQueue, action: session.resumeQueue)
                            .buttonStyle(.borderless)
                    }
                }
                .font(.dahliaSecondary)
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(session.pendingManualInputs) { input in
                            ChatQueuedInputRow(session: session, input: input)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
        }

        if LiveCanvasCoordinator.shared.isFollowing(threadID: session.backendThreadID) {
            HStack(alignment: .firstTextBaseline) {
                Label(L10n.liveCanvasReceiving, systemImage: "waveform")
                Spacer()
                ChatIconButton(label: L10n.liveCanvasStop, systemImage: "stop.circle") {
                    LiveCanvasCoordinator.shared.stop()
                }
            }
            .font(.dahliaBody)
            .foregroundStyle(DahliaDesign.secondaryTextColor)
            .padding(.horizontal, ChatDesign.contentHorizontalPadding)
            .padding(.vertical, 6)
        }

        if session.startsFreshSession {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.chatFreshSessionArmed).foregroundStyle(.primary)
                        Text(L10n.chatFreshSessionArmedDetail).font(.dahliaSecondary)
                    }
                } icon: {
                    Image(systemName: "eraser")
                }
                Spacer()
                ChatIconButton(label: L10n.chatKeepCurrentSession, systemImage: "xmark") {
                    session.startsFreshSession = false
                }
            }
            .font(.dahliaBody)
            .foregroundStyle(DahliaDesign.secondaryTextColor)
            .padding(.horizontal, ChatDesign.contentHorizontalPadding)
            .padding(.vertical, 6)
        }

        if !session.mcpServersNeedingSignIn.isEmpty {
            Label(L10n.chatMCPSignInRequired(session.mcpServersNeedingSignIn.formatted(.list(type: .and))), systemImage: "key.fill")
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                .padding(.vertical, 6)
        }

        if let noticeMessage = session.noticeMessage {
            Label(noticeMessage, systemImage: "info.circle.fill")
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, ChatDesign.contentHorizontalPadding)
                .padding(.vertical, 6)
        }

        if session.isReadOnly {
            HStack {
                Text(session.intakeContext.map { L10n.chatIntakeReadOnly($0.sourceName) } ?? L10n.chatReadOnly)
                    .foregroundStyle(.secondary)
                Spacer()
                if session.isGenerating {
                    ChatActionButton(
                        label: L10n.stopGenerating,
                        systemImage: "stop.fill",
                        isEnabled: !session.isTurnCleanupPending,
                        action: session.stop
                    )
                }
            }
            .font(.dahliaBody)
            .padding()
        } else if let request = session.pendingUserInput {
            ChatUserInputView(
                request: request,
                isEnabled: session.respondingUserInputID == nil,
                onSubmit: { answer in
                    session.respondToUserInput(id: request.id, answer: answer)
                },
                onStop: session.stop
            )
            .padding(.horizontal, ChatDesign.composerHorizontalPadding)
            .padding(.bottom, ChatDesign.composerBottomPadding)
        } else if let pendingApproval = session.pendingApproval {
            ChatApprovalView(
                request: pendingApproval,
                isDecisionEnabled: session.canDecidePendingApproval,
                onDecide: session.respondToApproval
            )
            .padding(.horizontal, ChatDesign.composerHorizontalPadding)
            .padding(.bottom, ChatDesign.composerBottomPadding)
        } else {

            ChatComposer(
                session: session,
                configurationPresentation: configurationPresentation
            )
            .padding(.horizontal, ChatDesign.composerHorizontalPadding)
            .padding(.bottom, ChatDesign.composerBottomPadding)
        }
    }

    private func meetingHoverCard(id: UUID) async -> MeetingSidebarHoverCard? {
        guard let content = await sidebarViewModel.meetingHoverCardContent(id: id) else { return nil }
        let item = content.item
        return MeetingSidebarHoverCard(
            item: item,
            description: content.description,
            isActiveRecording: false,
            projectAppearance: content.projectAppearance
        )
    }

    private var showsEmptyState: Bool {
        session.messages.isEmpty && session.earlierMessagesCursor == nil && !session.showsStandaloneThinking
    }

    private var emptyState: some View {
        ChatEmptyStateView(
            hasRecentThreads: !coordinator.history.isEmpty,
            showsProjectOrganizationShortcut: session.showsProjectOrganizationShortcut,
            isProjectOrganizationShortcutEnabled: session.canSendProjectOrganizationShortcut,
            onOrganizeRecentMeetingsAndProjects: { session.sendProjectOrganizationShortcut() },
            meetingReviewShortcutTitle: session.showsMeetingReviewShortcut
                ? ChatMeetingReviewShortcut.title
                : nil,
            isMeetingReviewShortcutEnabled: session.canSendMeetingReviewShortcut,
            onReviewMeeting: session.sendMeetingReviewShortcut,
            onShowAll: showHistory
        )
    }

    private var readOnlyEmptyState: some View {
        ContentUnavailableView {
            if session.intakeContext != nil {
                Label(L10n.chatIntakeEmptyTitle, systemImage: "tray.and.arrow.down")
            } else {
                Label(L10n.chatReadOnlyEmptyTitle, systemImage: "bubble.left.and.bubble.right")
            }
        } description: {
            Text(session.intakeContext.map { L10n.chatIntakeEmptyDescription($0.sourceName) } ?? L10n.chatReadOnlyEmptyDescription)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var showsWelcome: Bool {
        // A read-only thread (scheduled results or event intake) never takes a first message, so it skips the welcome.
        !isSidePanel && agent == nil && session.canShowEditableEmptyState && showsEmptyState && !showsHistory
    }

    private func prepare() async {
        updateMeetingCatalog()
        await coordinator.restoreSession(session)
        if coordinator.history.isEmpty {
            await coordinator.refreshHistory()
        }
    }

    private func updateMeetingCatalog() {
        session.updateAvailableMeetings(
            meetingReferences,
            catalogWorkspaceID: meetingCatalogWorkspaceID,
            isCatalogLoaded: isMeetingCatalogLoaded
        )
    }

    private func showHistory() {
        showsHistory = true
        Task { await coordinator.refreshHistory() }
    }

    private func hideHistory() {
        showsHistory = false
    }

    private func startNewChat() {
        showsHistory = false
        onNewChat()
    }

    private func openHistoryThread(_ thread: ChatThreadSummary) {
        showsHistory = false
        onOpenHistory(thread)
    }

    private func loadMoreHistory() {
        Task { await coordinator.loadMoreHistory() }
    }

    private func retryConnection() {
        Task { await coordinator.restoreSession(session) }
    }

    private func retryHistory() {
        Task { await coordinator.refreshHistory() }
    }
}
