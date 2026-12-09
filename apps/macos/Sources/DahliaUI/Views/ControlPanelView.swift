import DahliaDomain
import DahliaFoundation
import SwiftUI

private enum NotesEditorLayout {
    package static let editorPadding = EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
    /// `TextEditor` keeps a small internal inset on macOS, so the placeholder needs
    /// a matching offset instead of using the same outer padding.
    package static let placeholderPadding = EdgeInsets(top: 10, leading: 9, bottom: 0, trailing: 0)
}

/// メイン領域のタブ種別。
package enum DetailTab: String, CaseIterable, Identifiable {
    case summary
    case notes
    case screenshots
    case transcript
    /// Always shown; a meeting without a Canvas offers to ask chat to draw one.
    case canvas
    /// The artifacts linked to the meeting.
    case artifacts

    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .summary: L10n.summary
        case .notes: L10n.notes
        case .screenshots: L10n.screenshots
        case .transcript: L10n.transcript
        case .canvas: L10n.canvas
        case .artifacts: L10n.artifacts
        }
    }
}

/// メインコントロールウィンドウ（議事録ビュー）。
package struct ControlPanelView: View {
    @Environment(\.resourceLocator) var resources
    var liveCanvas: LiveCanvasCoordinator { viewModel.liveCanvas }
    @Preference(UIPreferenceKeys.mainContentWidth) var mainContentWidth = ContentWidth.mainDefault
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package let recordingCoordinator: MeetingLaunchCoordinator
    package let onPresentSummaryGeneration: () -> Void
    @Binding var selectedTab: DetailTab
    @Binding var expandedScreenshot: ExpandedScreenshotPresentation?

    @Environment(MainWindowNavigation.self) private var mainWindowNavigation
    @Environment(ChatCoordinator.self) var chatCoordinator
    @Environment(\.locale) private var locale
    @Environment(\.openWindow) var openWindow
    @Environment(AppSettings.self) private var appSettings
    @State var canvasModel = MeetingCanvasModel()
    @State private var isConfirmingCanvasDeletion = false
    @State var meetingSlides = SlidesListModel()
    @State var pendingArtifactDeletion: SlidesListModel.Item?
    @State var isCanvasOpenHovered = false
    @Preference(UIPreferenceKeys.screenshotMinimumWidth) private var screenshotMinimumWidth = ScreenshotGridSizing.defaultMinimumWidth
    @State private var notesEditorError = ""
    @State private var isSelectingScreenshots = false
    @State private var selectedScreenshotIds: Set<UUID> = []
    @State private var isConfirmingScreenshotDeletion = false
    @State var isEditingMeetingName = false
    @State var editingMeetingName = ""
    @State var pendingMeetingDeletion: MeetingDeletionRequest?
    @State var didTapInsideMeetingNameEditor = false
    @State var didTapInsideNotesField = false
    @FocusState var isMeetingNameFieldFocused: Bool
    @FocusState var isNotesFieldFocused: Bool

    package var body: some View {
        Group {
            switch selectedTab {
            case .transcript:
                TranscriptTabView(
                    store: viewModel.details.store,
                    showsTranslatedText: viewModel.showsTranscriptTranslations,
                    retryInitialMeetingLoad: viewModel.details.retryInitialMeetingLoad
                ) {
                    pageHeader
                }
            case .screenshots:
                screenshotsTabContent
            case .canvas:
                canvasTabContent
            case .artifacts:
                artifactsTabContent
            default:
                ScrollView {
                    VStack(spacing: 0) {
                        pageHeader
                        tabContent
                    }
                    .frame(maxWidth: mainContentWidth.maxWidth)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(minWidth: MainSidebarLayout.minimumDetailWidth, minHeight: 500)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onPreferenceChange(DocumentEditorErrorPreferenceKey.self) { notesEditorError = $0 }
        // Pinned below every tab so a banner stays visible however far the tab's content scrolls.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                pageFooter
                if selectedTab == .notes, !notesEditorError.isEmpty {
                    DetailErrorBanner(message: notesEditorError, tint: .orange)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: mainContentWidth.maxWidth)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .simultaneousGesture(
            TapGesture().onEnded {
                dismissFocusedInputs()
            }
        )
        .onChange(of: viewModel.summaries.requestShowSummaryTab) {
            updateSummaryTabSelection()
        }
        .onChange(of: viewModel.requestOpenScreenshotID) {
            openRequestedScreenshot(in: viewModel.screenshotCapture.screenshotStore.records)
        }
        .onChange(of: viewModel.screenshotCapture.screenshotStore.contentRevision) {
            openRequestedScreenshot(in: viewModel.screenshotCapture.screenshotStore.records)
        }
        .onChange(of: isSelectingScreenshots) { _, isSelecting in
            if !isSelecting {
                selectedScreenshotIds.removeAll()
            }
        }
        .task(id: viewModel.details.currentMeetingId) {
            canvasModel.show(meetingID: viewModel.details.currentMeetingId, store: viewModel.details.canvasPresentation)
            meetingSlides.show(
                workspaceID: viewModel.details.currentMeetingId.flatMap { _ in sidebarViewModel.currentWorkspace?.id },
                meetingID: viewModel.details.currentMeetingId,
                store: viewModel.details.artifactPresentation
            )
        }
        .confirmationDialog(L10n.deleteCanvasConfirmation, isPresented: $isConfirmingCanvasDeletion, titleVisibility: .visible) {
            Button(L10n.delete, role: .destructive) {
                Task { try? await canvasModel.delete() }
            }
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.deleteCanvasWarning)
        }
        .onChange(of: displayedMeetingIdentity) { _, _ in
            viewModel.summaries.requestShowSummaryTab = false
            cancelMeetingRename()
            isSelectingScreenshots = false
            selectedScreenshotIds.removeAll()
        }
        .confirmationDialog(
            L10n.deleteCount(selectedScreenshotIds.count),
            isPresented: $isConfirmingScreenshotDeletion,
            titleVisibility: .visible
        ) {
            Button(L10n.delete, role: .destructive, action: confirmDeleteSelectedScreenshots)
            Button(L10n.cancel, role: .cancel) {}
        } message: {
            Text(L10n.deleteSelectedScreenshotsConfirmation)
        }
        .meetingDeletionConfirmation(request: $pendingMeetingDeletion) { meetingIds in
            sidebarViewModel.deleteMeetings(ids: meetingIds)
            if let meetingId = viewModel.details.currentMeetingId,
               meetingIds.contains(meetingId) {
                viewModel.details.clearCurrentMeeting()
            }
        }
    }

    // MARK: - Tab Contents

    var pageHeader: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                // 準備中プログレス
                if viewModel.isPreparingAnalyzer {
                    ProgressView(L10n.preparingSpeechRecognition)
                        .progressViewStyle(.linear)
                }

                if let meetingTitle = displayedMeetingTitle,
                   viewModel.details.hasDraftMeeting || viewModel.details.currentMeetingId != nil {
                    MeetingDetailHeader(
                        viewModel: viewModel,
                        sidebarViewModel: sidebarViewModel,
                        recordingCoordinator: recordingCoordinator,
                        title: meetingTitle,
                        metadataText: meetingMetadataText,
                        calendarEvent: displayedCalendarEvent,
                        isEditing: $isEditingMeetingName,
                        editingName: $editingMeetingName,
                        isFocused: $isMeetingNameFieldFocused,
                        onBeginEditing: beginMeetingRename,
                        onCommit: commitMeetingRename,
                        onCancel: cancelMeetingRename,
                        onEditorTap: markMeetingNameEditorTap,
                        onPresentSummaryGeneration: onPresentSummaryGeneration
                    )
                }

                MeetingDetailNavigationBar(
                    selection: $selectedTab,
                    viewModel: viewModel,
                    canEdit: sidebarViewModel.canEditCurrentWorkspace,
                    showsCanvas: canvasModel.canvas != nil,
                    onRename: beginMeetingRename,
                    onDelete: requestCurrentMeetingDeletion,
                    onDeleteCanvas: { isConfirmingCanvasDeletion = true }
                )
            }
            .padding(.horizontal, DahliaDesign.detailHorizontalPadding)
            .padding(.top, DahliaDesign.detailTopPadding)

            Divider()
                .opacity(0.5)

        }
    }

    private var pageFooter: some View {
        VStack(spacing: 0) {
            RecordingStartFailureBanner(message: viewModel.recordingStartFailure, onDismiss: viewModel.dismissRecordingStartFailure)
            if let batchTranscriptionState = viewModel.batch.batchTranscriptionState {
                BatchTranscriptionStatusBanner(
                    state: batchTranscriptionState,
                    canAct: viewModel.batch.canStartOrResumeBatchTranscription,
                    actionTitle: viewModel.batch.batchTranscriptionActionTitle,
                    onAction: viewModel.batch.presentAvailableBatchRetranscription,
                    onDiscard: viewModel.batch.discardFailedBatchTranscription,
                    onKeepCurrentTranscript: viewModel.batch.cancelFailedBatchRetranscription
                )
            }

            // エラー表示
            if let error = viewModel.errorMessage {
                DetailErrorBanner(message: error, tint: .red, onDismiss: viewModel.dismissErrorMessage)
            }

            if let summaryError = viewModel.summaries.summaryError {
                DetailErrorBanner(message: summaryError, tint: .red)
            }
        }
    }

    private var screenshotsTabContent: some View {
        ScreenshotTabContentView(
            screenshotStore: viewModel.screenshotCapture.screenshotStore,
            // The collection hosts these in AppKit, which does not inherit the SwiftUI environment.
            pageHeader: AnyView(pageHeader.environment(mainWindowNavigation).environment(chatCoordinator).environment(\.locale, locale)),
            meetingID: viewModel.details.currentMeetingId,
            recordingSessions: viewModel.details.store.recordingSessions,
            fallbackTimeBase: screenshotTimeBase,
            minimumItemWidth: $screenshotMinimumWidth,
            isSelecting: $isSelectingScreenshots,
            selectedScreenshotIDs: $selectedScreenshotIds,
            referencedScreenshotIDs: referencedScreenshotIds,
            isDeletionDisabled: !sidebarViewModel.canEditCurrentWorkspace
                || viewModel.summaries.isSummaryGenerating || viewModel.screenshotCapture.isDeletingScreenshots,
            open: { openScreenshot($0, previewImage: $1, scope: .allScreenshots) },
            download: viewModel.screenshotCapture.downloadScreenshot,
            delete: viewModel.screenshotCapture.deleteScreenshot,
            deleteSelected: deleteSelectedScreenshots
        )
    }

    func openScreenshot(
        _ screenshot: MeetingScreenshotRecord,
        previewImage: CGImage?,
        scope: ExpandedScreenshotPresentation.Scope
    ) {
        let presentation = ExpandedScreenshotPresentation(
            screenshot: screenshot,
            previewImage: previewImage,
            requestedAt: .now,
            scope: scope
        )
        withAnimation(.easeOut(duration: 0.15)) {
            expandedScreenshot = presentation
        }
    }

    func openSummaryScreenshot(_ screenshotID: UUID, previewImage: CGImage) {
        guard let screenshot = screenshotRecord(withID: screenshotID) else { return }
        openScreenshot(screenshot, previewImage: previewImage, scope: .summary)
    }

    private func openRequestedScreenshot(in records: [MeetingScreenshotRecord]) {
        guard let id = viewModel.requestOpenScreenshotID,
              let screenshot = records.first(where: { $0.id == id }) else { return }
        selectedTab = .screenshots
        openScreenshot(screenshot, previewImage: nil, scope: .allScreenshots)
        viewModel.requestOpenScreenshotID = nil
    }

    private func screenshotRecord(withID id: UUID) -> MeetingScreenshotRecord? {
        viewModel.screenshotCapture.screenshotStore.records.first { $0.id == id }
    }

    private func deleteSelectedScreenshots() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        isConfirmingScreenshotDeletion = true
    }

    private func confirmDeleteSelectedScreenshots() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        viewModel.screenshotCapture.deleteScreenshots(ids: selectedScreenshotIds)
        selectedScreenshotIds.removeAll()
        isSelectingScreenshots = false
    }

    // MARK: - Computed

    var currentMeetingItem: MeetingDetailItem? {
        guard let meetingId = viewModel.details.currentMeetingId else { return nil }
        guard sidebarViewModel.selectedMeetingDetail?.meetingId == meetingId else { return nil }
        return sidebarViewModel.selectedMeetingDetail
    }

    private var displayedCalendarEvent: CalendarEventDisplayInfo? {
        currentMeetingItem?.calendarEvent
            ?? viewModel.details.draftMeeting?.linkedCalendarEvent.map { CalendarEventDisplayInfo(event: $0) }
    }

    private var screenshotTimeBase: Date {
        viewModel.details.store.timeBase
    }

    private var referencedScreenshotIds: Set<UUID> {
        viewModel.summaries.currentSummaryDocument?.referencedScreenshotIds ?? []
    }

    func summaryTranscriptText(for reference: TranscriptReference) -> String? {
        let time = reference.time.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !time.isEmpty else { return nil }

        let timeBase = viewModel.details.store.timeBase
        let recordingSessions = viewModel.details.store.recordingSessions
        return viewModel.details.store.segments.first { segment in
            Formatters.elapsedHHmmss(
                at: segment.startTime,
                sessionId: segment.sessionId,
                sessions: recordingSessions,
                fallbackTimeBase: timeBase
            ) == time
        }?.displayText.nilIfBlank
    }

}
