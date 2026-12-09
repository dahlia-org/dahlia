import DahliaDomain
import DahliaFoundation
import SwiftUI

package extension ContentView {
    @ViewBuilder
    var body: some View {
        @Bindable var batch = viewModel.batch
        presentedContent
            .background { chatNavigationObservation }
            .onChange(of: mainWindowNavigation.pendingChatCommands.last?.id, initial: true) {
                for command in mainWindowNavigation.takeChatCommands() {
                    handleChatNavigation(command.destination)
                }
            }
            .onChange(of: mainWindowNavigation.isShowingSettings ? nil : shownAgent?.id, initial: true) { _, agentID in
                botPanel.agentID = agentID
            }
            .task(id: appDatabase.map(ObjectIdentifier.init)) {
                if let threads = appDatabase?.chatThreads { await chatCoordinator.observeSettledThreads(in: threads) }
            }
            .task(id: botPanel.inboxObservationID) {
                if let inbox = appDatabase?.agentInbox { await botPanel.observeInbox(in: inbox) }
            }
            .task(id: botPanel.agentID) {
                if let inbox = appDatabase?.agentInbox { await botPanel.observeTasks(in: inbox) }
            }
            .task {
                if let inbox = appDatabase?.agentInbox { await agents.observeOpenItems(in: inbox) }
            }
            .task(id: sidebarViewModel.currentWorkspace?.id) {
                await sidebarViewModel.refreshUnprocessedRecordings()
            }
            .onChange(of: sidebarViewModel.currentWorkspace?.id) {
                chatCoordinator.showsHistory = false
                dismissChatConfiguration()
                searchModel.resetForWorkspaceChange(using: sidebarViewModel)
                syncChatContext()
            }
            .onChange(of: viewModel.batch.batchTranscriptionState) { _, state in
                guard state?.changesUnprocessedRecordingsProjection != false else { return }
                Task { await sidebarViewModel.refreshUnprocessedRecordings() }
            }
            .onChange(of: viewModel.batch.offscreenBatchTranscriptionChangeToken) { _, _ in
                Task { await sidebarViewModel.refreshUnprocessedRecordings() }
            }
            .alert(item: $batch.batchTranscriptionRecoveryAlert) { alert in
                Alert(
                    title: Text(L10n.batchTranscriptionRecoveryFailedTitle),
                    message: Text(alert.message),
                    primaryButton: .default(Text(L10n.retry), action: viewModel.batch.retryBatchTranscriptionRecovery),
                    secondaryButton: .cancel()
                )
            }
            .onChange(of: sidebarViewModel.selectedMeetingIds) { oldValue, newValue in
                guard oldValue != newValue else { return }
                if !newValue.isEmpty {
                    mainWindowNavigation.showMeetings()
                    isShowingUnprocessedRecordings = false
                }
                if newValue.count == 1,
                   let meetingID = newValue.first,
                   Self.shouldRecordMeetingNavigation(
                       isRecordingStartPending: viewModel.isRecordingStartPending,
                       hasDraftMeeting: viewModel.details.hasDraftMeeting
                   ) {
                    mainWindowNavigation.recordNavigation(to: .meeting(meetingID))
                }
                if newValue.count != 1 {
                    if !newValue.isEmpty || !viewModel.details.hasDraftMeeting {
                        viewModel.details.clearCurrentMeeting()
                    }
                }
                if newValue.isEmpty {
                    mainWindowNavigation.recordUpcomingScheduleIfVisible(isShowingUpcomingSchedule)
                }
                syncChatContext()
            }
            .onChange(of: sidebarViewModel.selectedMeetingDetail) { _, _ in
                loadSelectedMeetingIfPossible()
            }
            .onChange(of: canLoadSelectedMeeting) { _, canLoad in
                guard canLoad else { return }
                loadSelectedMeetingIfPossible()
            }
            .onChange(of: viewModel.details.currentMeetingId) { oldId, newId in
                guard oldId != newId else { return }
                if let newId,
                   sidebarViewModel.selectedMeetingId != newId,
                   Self.shouldSelectCurrentMeeting(newId, at: mainWindowNavigation.currentLocation) {
                    sidebarViewModel.selectMeeting(newId)
                }
                syncChatContext()
            }
            .onChange(of: viewModel.details.draftMeeting) { _, newDraft in
                if newDraft != nil {
                    syncDraftNavigation()
                }
                syncChatContext()
            }
            .onChange(of: viewModel.details.pendingDraftMaterializations, initial: true) { _, _ in
                for materialization in viewModel.consumeDraftMaterializations() {
                    mainWindowNavigation.replaceDraftNavigation(
                        draftID: materialization.draftID,
                        with: materialization.meetingID
                    )
                }
            }
            .onChange(of: viewModel.notes.text) { _, _ in
                syncDraftNavigation()
            }
            .onChange(of: mainWindowNavigation.section) { _, section in
                switch section {
                case .projects:
                    prepareSectionWithoutMeeting()
                case .meetings:
                    recordShownMeetingsLocation()
                    syncChatContext()
                case .chat:
                    break
                }
            }
            .onChange(of: sidebarViewModel.workspaceChangeToken) { _, _ in
                // MCP ヘルパーなど別プロセスが要約を書き換えた場合に Summary タブを追従させる。
                viewModel.summaries.reloadSummaryDocument()
            }
            .onAppear {
                prepareInitialPresentation()
            }
            .task { syncChatContext() }
    }
}
