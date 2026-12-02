import DahliaRuntimeSupport
import SwiftUI

private enum NotesEditorLayout {
    static let editorPadding = EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
    /// `TextEditor` keeps a small internal inset on macOS, so the placeholder needs
    /// a matching offset instead of using the same outer padding.
    static let placeholderPadding = EdgeInsets(top: 10, leading: 9, bottom: 0, trailing: 0)
}

/// メイン領域のタブ種別。
enum DetailTab: String, CaseIterable, Identifiable {
    case summary
    case notes
    case screenshots
    case transcript
    /// Always shown; a meeting without a Canvas offers to ask chat to draw one.
    case canvas
    /// The artifacts linked to the meeting.
    case artifacts

    var id: String { rawValue }

    var label: String {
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
struct ControlPanelView: View {
    @AppStorage(ContentWidth.mainUserDefaultsKey) private var mainContentWidth = ContentWidth.mainDefault
    @ObservedObject var viewModel: CaptionViewModel
    var sidebarViewModel: SidebarViewModel
    let recordingCoordinator: RecordingCoordinator
    let onPresentSummaryGeneration: () -> Void
    @Binding var selectedTab: DetailTab
    @Binding var expandedScreenshot: ExpandedScreenshotPresentation?

    @Environment(MainWindowNavigation.self) private var mainWindowNavigation
    @Environment(ChatCoordinator.self) private var chatCoordinator
    @Environment(\.locale) private var locale
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var appSettings = AppSettings.shared
    @StateObject private var canvasModel = MeetingCanvasModel()
    @State private var isConfirmingCanvasDeletion = false
    @StateObject private var meetingSlides = SlidesListModel()
    @State private var pendingArtifactDeletion: SlidesListModel.Item?
    @State private var isCanvasOpenHovered = false
    @AppStorage("screenshotMinimumWidth") private var screenshotMinimumWidth = ScreenshotGridSizing.defaultMinimumWidth
    @State private var notesEditorError = ""
    @State private var isSelectingScreenshots = false
    @State private var selectedScreenshotIds: Set<UUID> = []
    @State private var isConfirmingScreenshotDeletion = false
    @State private var isEditingMeetingName = false
    @State private var editingMeetingName = ""
    @State private var pendingMeetingDeletion: MeetingDeletionRequest?
    @State private var didTapInsideMeetingNameEditor = false
    @State private var didTapInsideNotesField = false
    @FocusState private var isMeetingNameFieldFocused: Bool
    @FocusState private var isNotesFieldFocused: Bool

    var body: some View {
        Group {
            switch selectedTab {
            case .transcript:
                TranscriptTabView(
                    store: viewModel.store,
                    showsTranslatedText: viewModel.showsTranscriptTranslations,
                    retryInitialMeetingLoad: viewModel.retryInitialMeetingLoad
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
        .onChange(of: viewModel.requestShowSummaryTab) {
            updateSummaryTabSelection()
        }
        .onChange(of: viewModel.requestOpenScreenshotID) {
            openRequestedScreenshot(in: viewModel.screenshotStore.records)
        }
        .onReceive(viewModel.screenshotStore.$records) { records in
            openRequestedScreenshot(in: records)
        }
        .onChange(of: isSelectingScreenshots) { _, isSelecting in
            if !isSelecting {
                selectedScreenshotIds.removeAll()
            }
        }
        .task(id: viewModel.currentMeetingId) {
            canvasModel.show(meetingID: viewModel.currentMeetingId, dbQueue: viewModel.documentDatabaseQueue)
            meetingSlides.show(
                workspaceID: viewModel.currentMeetingId.flatMap { _ in sidebarViewModel.currentWorkspace?.id },
                meetingID: viewModel.currentMeetingId,
                dbQueue: viewModel.documentDatabaseQueue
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
            viewModel.requestShowSummaryTab = false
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
            if let meetingId = viewModel.currentMeetingId,
               meetingIds.contains(meetingId) {
                viewModel.clearCurrentMeeting()
            }
        }
    }

    // MARK: - Tab Contents

    private var pageHeader: some View {
        VStack(spacing: 0) {
            VStack(spacing: 12) {
                // 準備中プログレス
                if viewModel.isPreparingAnalyzer {
                    ProgressView(L10n.preparingSpeechRecognition)
                        .progressViewStyle(.linear)
                }

                if let meetingTitle = displayedMeetingTitle,
                   viewModel.hasDraftMeeting || viewModel.currentMeetingId != nil {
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
            if let batchTranscriptionState = viewModel.batchTranscriptionState {
                BatchTranscriptionStatusBanner(
                    state: batchTranscriptionState,
                    canAct: viewModel.canStartOrResumeBatchTranscription,
                    actionTitle: viewModel.batchTranscriptionActionTitle,
                    onAction: viewModel.presentAvailableBatchRetranscription,
                    onDiscard: viewModel.discardFailedBatchTranscription,
                    onKeepCurrentTranscript: viewModel.cancelFailedBatchRetranscription
                )
            }

            // エラー表示
            if let error = viewModel.errorMessage {
                DetailErrorBanner(message: error, tint: .red, onDismiss: viewModel.dismissErrorMessage)
            }

            if let summaryError = viewModel.summaryError {
                DetailErrorBanner(message: summaryError, tint: .red)
            }
        }
    }

    private var tabContent: some View {
        Group {
            switch selectedTab {
            case .summary:
                summaryTabContent
            case .notes:
                notesTabContent
            case .transcript, .screenshots, .canvas, .artifacts:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 280)
        .background {
            Rectangle().fill(tabContentBackgroundColor)
        }

    }

    /// Laid out like the Canvas tab, so the header keeps the width of the other tabs.
    private var artifactsTabContent: some View {
        VStack(spacing: 0) {
            pageHeader
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
            if meetingSlides.items.isEmpty {
                ContentUnavailableView {
                    Label(L10n.noMeetingArtifacts, systemImage: "rectangle.on.rectangle")
                } description: {
                    Text(L10n.noArtifactsDescription)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ArtifactListHeader()
                        Divider()
                        ForEach(meetingSlides.items) { item in
                            ArtifactRow(item: item, canEdit: sidebarViewModel.canEditCurrentWorkspace) { pendingArtifactDeletion = item }
                            Divider()
                        }
                    }
                    .padding(.horizontal, DahliaDesign.tabContentInset)
                    .padding(.top, DahliaDesign.tabContentInset)
                    .frame(maxWidth: mainContentWidth.maxWidth)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .artifactDeletionConfirmation($pendingArtifactDeletion) { item in
            Task { try? await meetingSlides.delete(item.id) }
        }
    }

    /// The page renders in a web view so its layout runs in the WebContent process; the header stays native above it.
    private var canvasTabContent: some View {
        VStack(spacing: 0) {
            pageHeader
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
            if let canvas = canvasModel.canvas, let meetingID = canvasModel.meetingID {
                HStack(alignment: .top) {
                    Text(verbatim: canvas.title)
                        .font(.system(size: DahliaTypography.size(offset: 6), weight: .bold))
                        .textSelection(.enabled)
                    Spacer(minLength: 12)
                    Button {
                        openWindow(id: WindowID.canvas, value: meetingID)
                    } label: {
                        Label(L10n.openCanvasWindow, systemImage: "arrow.up.forward.app")
                            .labelStyle(.iconOnly)
                            .dahliaFixedSymbol()
                            .frame(width: DahliaDesign.windowHeaderControlSize, height: DahliaDesign.windowHeaderControlSize)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .background(
                        isCanvasOpenHovered ? DahliaDesign.contentHighlightColor : .clear,
                        in: .rect(cornerRadius: DahliaDesign.Highlight.regularCornerRadius)
                    )
                    .onHover { isCanvasOpenHovered = $0 }
                    .dahliaHoverHelp(label: L10n.openCanvasWindow)
                }
                .padding(.horizontal, DahliaDesign.tabContentInset)
                .padding(.top, DahliaDesign.tabContentInset)
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
                .zIndex(1)
                CanvasWebSurface(
                    contentID: meetingID,
                    canvas: MeetingCanvas(blocks: canvas.blocks)
                )
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
            } else if canvasModel.isLoaded || viewModel.currentMeetingId == nil {
                ContentUnavailableView {
                    Label(L10n.noCanvasYet, systemImage: "rectangle.on.rectangle")
                } description: {
                    Text(L10n.noCanvasDescription)
                } actions: {
                    Button(L10n.createCanvas, systemImage: "sparkles", action: createCanvas)
                        .buttonStyle(.dahlia(.primary))
                        // A draft meeting has no row for the Canvas to belong to until recording saves it.
                        .disabled(viewModel.currentMeetingId == nil || !sidebarViewModel.canEditCurrentWorkspace)
                    if let meetingID = viewModel.currentMeetingId, viewModel.recordingMeetingId == meetingID,
                       LiveCanvasCoordinator.shared.meetingID != meetingID {
                        Button(L10n.liveCanvasStart, systemImage: "sparkles.rectangle.stack", action: drawLive)
                            // Only a recording that saves its speech while it records can be drawn live.
                            .disabled(!viewModel.isListening || !viewModel.savesSpeechWhileRecording || !sidebarViewModel.canEditCurrentWorkspace)
                            .dahliaHoverHelp(label: viewModel.savesSpeechWhileRecording ? L10n.liveCanvasHelp : L10n.liveCanvasNextRecording)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Spacer()
            }
        }
    }

    private func createCanvas() {
        guard let meetingID = viewModel.currentMeetingId,
              let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = viewModel.documentDatabaseQueue,
              sidebarViewModel.canEditCurrentWorkspace else { return }
        let target = ChatMeetingTarget(workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue)
        if let previousID = chatCoordinator.sendInNewDockedChat(L10n.createCanvasPrompt, meetingTarget: target) {
            openWindow(id: WindowID.chat, value: previousID)
        }
    }

    private func drawLive() {
        guard let meetingID = viewModel.currentMeetingId, let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = viewModel.documentDatabaseQueue else { return }
        LiveCanvasCoordinator.shared.start(
            meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue, chatCoordinator: chatCoordinator, fromStart: true
        )
    }

    private var summaryTabContent: some View {
        SummaryTabContentView(
            screenshotStore: viewModel.screenshotStore,
            meetingID: viewModel.currentMeetingId,
            dbQueue: viewModel.documentDatabaseQueue,
            document: viewModel.currentSummaryDocument,
            hasSummary: viewModel.hasCurrentMeetingSummary,
            showsHistory: sidebarViewModel.currentWorkspace.map { $0.url == nil } == true,
            canPromote: sidebarViewModel.currentWorkspace != nil,
            onPromoted: { [meetingID = viewModel.currentMeetingId] document in
                guard let meetingID else { return }
                viewModel.applyPromotedSummary(document, meetingID: meetingID)
            },
            openScreenshot: openSummaryScreenshot,
            transcriptText: summaryTranscriptText
        )
        .id(viewModel.currentMeetingId)
    }

    private var notesTabContent: some View {
        Group {
            if let dbQueue = viewModel.documentDatabaseQueue {
                let documentID = viewModel.currentMeetingId ?? viewModel.draftMeeting?.id
                DocumentEditorView(
                    dbQueue: dbQueue,
                    meetingID: viewModel.currentMeetingId,
                    orphan: sidebarViewModel.currentWorkspace.flatMap { workspace in
                        documentID.map { id in
                            .init(
                                workspaceID: workspace.id,
                                meetingID: id,
                                name: viewModel.draftMeeting?.title ?? "Notes"
                            )
                        }
                    },
                    editable: sidebarViewModel.canEditCurrentWorkspace,
                    resolveMeeting: {
                        guard viewModel.currentMeetingId == documentID || viewModel.draftMeeting?.id == documentID else { return nil }
                        return viewModel.materializeDraftMeeting()
                    }
                )
                .id(viewModel.currentMeetingId ?? viewModel.draftMeeting?.id)
            }
        }
        .padding(DahliaDesign.tabContentInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func notesEditorHeight(for availableHeight: CGFloat) -> CGFloat {
        let reservedBottomSpace: CGFloat = 96
        let minimumHeight: CGFloat = 140
        let preferredHeight = availableHeight * 0.85
        let maximumHeight = max(minimumHeight, availableHeight - reservedBottomSpace)
        return min(max(minimumHeight, preferredHeight), maximumHeight)
    }

    private var screenshotsTabContent: some View {
        ScreenshotTabContentView(
            screenshotStore: viewModel.screenshotStore,
            // The collection hosts these in AppKit, which does not inherit the SwiftUI environment.
            pageHeader: AnyView(pageHeader.environment(mainWindowNavigation).environment(chatCoordinator).environment(\.locale, locale)),
            meetingID: viewModel.currentMeetingId,
            recordingSessions: viewModel.store.recordingSessions,
            fallbackTimeBase: screenshotTimeBase,
            minimumItemWidth: $screenshotMinimumWidth,
            isSelecting: $isSelectingScreenshots,
            selectedScreenshotIDs: $selectedScreenshotIds,
            referencedScreenshotIDs: referencedScreenshotIds,
            isDeletionDisabled: !sidebarViewModel.canEditCurrentWorkspace
                || viewModel.isSummaryGenerating || viewModel.isDeletingScreenshots,
            open: { openScreenshot($0, previewImage: $1, scope: .allScreenshots) },
            download: viewModel.downloadScreenshot,
            delete: viewModel.deleteScreenshot,
            deleteSelected: deleteSelectedScreenshots
        )
    }

    private func openScreenshot(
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

    private func openSummaryScreenshot(_ screenshotID: UUID, previewImage: CGImage) {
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
        viewModel.screenshotStore.records.first { $0.id == id }
    }

    private func deleteSelectedScreenshots() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        isConfirmingScreenshotDeletion = true
    }

    private func confirmDeleteSelectedScreenshots() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        viewModel.deleteScreenshots(ids: selectedScreenshotIds)
        selectedScreenshotIds.removeAll()
        isSelectingScreenshots = false
    }

    // MARK: - Computed

    private var currentMeetingItem: MeetingDetailItem? {
        guard let meetingId = viewModel.currentMeetingId else { return nil }
        guard sidebarViewModel.selectedMeetingDetail?.meetingId == meetingId else { return nil }
        return sidebarViewModel.selectedMeetingDetail
    }

    private var displayedCalendarEvent: CalendarEventDisplayInfo? {
        currentMeetingItem?.calendarEvent
            ?? viewModel.draftMeeting?.linkedCalendarEvent.map { CalendarEventDisplayInfo(event: $0) }
    }

    private var screenshotTimeBase: Date {
        viewModel.store.timeBase
    }

    private var referencedScreenshotIds: Set<UUID> {
        viewModel.currentSummaryDocument?.referencedScreenshotIds ?? []
    }

    private func summaryTranscriptText(for reference: TranscriptReference) -> String? {
        let time = reference.time.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !time.isEmpty else { return nil }

        let timeBase = viewModel.store.timeBase
        let recordingSessions = viewModel.store.recordingSessions
        return viewModel.store.segments.first { segment in
            Formatters.elapsedHHmmss(
                at: segment.startTime,
                sessionId: segment.sessionId,
                sessions: recordingSessions,
                fallbackTimeBase: timeBase
            ) == time
        }?.displayText.nilIfBlank
    }

    private var displayedMeetingTitle: String? {
        if let currentMeetingItem {
            return currentMeetingItem.meetingName
        }
        if viewModel.currentMeetingId != nil {
            return ""
        }
        if viewModel.hasDraftMeeting {
            return viewModel.draftMeeting?.title ?? ""
        }
        return nil
    }

    private var displayedMeetingIdentity: String? {
        if let currentMeetingItem {
            return currentMeetingItem.meetingId.uuidString
        }
        if let currentMeetingId = viewModel.currentMeetingId {
            return currentMeetingId.uuidString
        }
        if viewModel.hasDraftMeeting {
            return "draft"
        }
        return nil
    }

    private var tabContentBackgroundColor: Color {
        selectedTab == .notes ? Color(nsColor: .textBackgroundColor) : Color(nsColor: .windowBackgroundColor)
    }

    private var meetingMetadataText: String {
        let activeRecordingStartedAt = viewModel.isListening
            && viewModel.recordingMeetingId == viewModel.currentMeetingId
            ? viewModel.store.recordingStartTime
            : nil
        let recordingStartedAt = currentMeetingItem?.recordingStartedAt
            ?? activeRecordingStartedAt
            ?? viewModel.draftMeeting?.linkedCalendarEvent?.startDate
            ?? viewModel.store.recordingStartTime
            ?? currentMeetingItem?.createdAt
            ?? Date.now
        var parts = [recordingStartedAt.formatted(date: .abbreviated, time: .shortened)]

        if let duration = currentMeetingItem?.duration {
            parts.append(formatDuration(duration))
        } else if viewModel.isListening {
            parts.append(L10n.recordingNow)
        }

        return parts.joined(separator: " · ")
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(0, Int(duration.rounded()))
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func beginMeetingRename() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        editingMeetingName = displayedMeetingTitle ?? ""
        isEditingMeetingName = true
        didTapInsideMeetingNameEditor = false
    }

    private func cancelMeetingRename() {
        editingMeetingName = displayedMeetingTitle ?? ""
        isEditingMeetingName = false
        isMeetingNameFieldFocused = false
        didTapInsideMeetingNameEditor = false
    }

    private func commitMeetingRename() {
        guard isEditingMeetingName else { return }
        let trimmed = editingMeetingName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let currentMeetingItem {
            sidebarViewModel.renameMeeting(id: currentMeetingItem.meetingId, newName: trimmed)
        } else if viewModel.hasDraftMeeting {
            viewModel.updateDraftMeetingTitle(trimmed)
            if let meetingId = viewModel.materializeDraftMeeting() {
                sidebarViewModel.selectMeeting(meetingId)
            }
        }
        isEditingMeetingName = false
        isMeetingNameFieldFocused = false
        didTapInsideMeetingNameEditor = false
    }

    private func requestCurrentMeetingDeletion() {
        guard sidebarViewModel.canEditCurrentWorkspace else { return }
        guard let meetingId = viewModel.currentMeetingId else { return }
        pendingMeetingDeletion = MeetingDeletionRequest(
            meetingIds: [meetingId],
            meetingName: displayedMeetingTitle?.nilIfBlank
        )
    }

    private func markMeetingNameEditorTap() {
        didTapInsideMeetingNameEditor = true
    }

    private func dismissFocusedInputs() {
        if didTapInsideMeetingNameEditor {
            didTapInsideMeetingNameEditor = false
        } else if isEditingMeetingName {
            isMeetingNameFieldFocused = false
        }

        if didTapInsideNotesField {
            didTapInsideNotesField = false
        } else if isNotesFieldFocused {
            isNotesFieldFocused = false
        }
    }

    private func updateSummaryTabSelection() {
        if viewModel.requestShowSummaryTab {
            selectedTab = .summary
            viewModel.requestShowSummaryTab = false
        }
    }

}
