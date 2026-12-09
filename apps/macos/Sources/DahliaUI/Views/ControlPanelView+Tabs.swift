import DahliaDomain
import DahliaFoundation
import SwiftUI

extension ControlPanelView {
    var tabContent: some View {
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
    var artifactsTabContent: some View {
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
    var canvasTabContent: some View {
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
                    resources: resources,
                    contentID: meetingID,
                    canvas: MeetingCanvas(blocks: canvas.blocks)
                )
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
            } else if canvasModel.isLoaded || viewModel.details.currentMeetingId == nil {
                ContentUnavailableView {
                    Label(L10n.noCanvasYet, systemImage: "rectangle.on.rectangle")
                } description: {
                    Text(L10n.noCanvasDescription)
                } actions: {
                    Button(L10n.createCanvas, systemImage: "sparkles", action: createCanvas)
                        .buttonStyle(.dahlia(.primary))
                        // A draft meeting has no row for the Canvas to belong to until recording saves it.
                        .disabled(viewModel.details.currentMeetingId == nil || !sidebarViewModel.canEditCurrentWorkspace)
                    if let meetingID = viewModel.details.currentMeetingId, viewModel.recordingMeetingId == meetingID,
                       liveCanvas.meetingID != meetingID {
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
        guard let meetingID = viewModel.details.currentMeetingId,
              let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = viewModel.details.documentDatabaseQueue,
              sidebarViewModel.canEditCurrentWorkspace else { return }
        let target = ChatMeetingTarget(workspaceID: workspaceID, meetingID: meetingID, dbQueue: dbQueue)
        if let previousID = chatCoordinator.sendInNewDockedChat(L10n.createCanvasPrompt, meetingTarget: target) {
            openWindow(id: WindowID.chat, value: previousID)
        }
    }

    private func drawLive() {
        guard let meetingID = viewModel.details.currentMeetingId, let workspaceID = sidebarViewModel.currentWorkspace?.id,
              let dbQueue = viewModel.details.documentDatabaseQueue else { return }
        liveCanvas.start(
            meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue, chatCoordinator: chatCoordinator, fromStart: true
        )
    }

    private var summaryTabContent: some View {
        SummaryTabContentView(
            screenshotStore: viewModel.screenshotCapture.screenshotStore,
            meetingID: viewModel.details.currentMeetingId,
            historyStore: viewModel.details.summaryHistory,
            document: viewModel.summaries.currentSummaryDocument,
            hasSummary: viewModel.summaries.hasCurrentMeetingSummary,
            showsHistory: sidebarViewModel.currentWorkspace.map { $0.url == nil } == true,
            canPromote: sidebarViewModel.currentWorkspace != nil,
            onPromoted: { [meetingID = viewModel.details.currentMeetingId] document in
                guard let meetingID else { return }
                viewModel.summaries.applyPromotedSummary(document, meetingID: meetingID)
            },
            openScreenshot: openSummaryScreenshot,
            transcriptText: summaryTranscriptText
        )
        .id(viewModel.details.currentMeetingId)
    }

    private var notesTabContent: some View {
        Group {
            if let documents = viewModel.details.documentPersistence {
                let documentID = viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id
                DocumentEditorView(
                    persistence: documents,
                    meetingID: viewModel.details.currentMeetingId,
                    orphan: sidebarViewModel.currentWorkspace.flatMap { workspace in
                        documentID.map { id in
                            .init(
                                workspaceID: workspace.id,
                                meetingID: id,
                                name: viewModel.details.draftMeeting?.title ?? "Notes"
                            )
                        }
                    },
                    editable: sidebarViewModel.canEditCurrentWorkspace,
                    resolveMeeting: {
                        guard viewModel.details.currentMeetingId == documentID || viewModel.details.draftMeeting?.id == documentID else { return nil }
                        return await viewModel.details.materializeDraftMeeting()
                    }
                )
                .id(viewModel.details.currentMeetingId ?? viewModel.details.draftMeeting?.id)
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

}
