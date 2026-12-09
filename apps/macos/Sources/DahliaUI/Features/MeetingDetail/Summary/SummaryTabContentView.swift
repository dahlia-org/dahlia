import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct SummaryTabContentView: View {
    @Bindable var screenshotStore: ScreenshotStore
    package let meetingID: UUID?
    package let historyStore: SummaryHistoryStore?
    @State private var history = SummaryHistoryModel()
    @State private var reload = 0
    @State private var loadMore = 0
    package let document: SummaryDocument?
    package let hasSummary: Bool
    /// False for a Workspace with a folder: its exported file follows only the latest summary.
    package let showsHistory: Bool
    package let canPromote: Bool
    package let onPromoted: (SummaryDocument) -> Void
    package let openScreenshot: (UUID, CGImage) -> Void
    package let transcriptText: (TranscriptReference) -> String?

    private var displayedDocument: SummaryDocument? {
        history.selectedVersion == nil ? document : history.document
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DahliaDesign.blockSpacing) {
            if hasSummary, showsHistory {
                HStack {
                    Picker(L10n.summaryVersion, selection: $history.selectedVersion) {
                        Text(L10n.summaryCurrentVersion).font(.dahliaBody).tag(nil as Int?)
                        if let selected = history.selectedVersion, !history.versions.contains(where: { $0.version == selected }) {
                            Text("v\(selected)").font(.dahliaBody).tag(Optional(selected))
                        }
                        ForEach(history.versions) { version in
                            Text(
                                "v\(version.version) · \(version.savedAt.formatted(date: .abbreviated, time: .shortened))"
                                    + (version.version == history.currentVersion ? " · \(L10n.summaryCurrentVersion)" : "")
                            )
                            .font(.dahliaBody)
                            .tag(Optional(version.version))
                        }
                    }
                    .font(.dahliaBody)
                    .fixedSize()
                    .disabled(history.isPromoting)
                    SummaryGenerationDetailsView(metadata: displayedDocument?.metadata)
                        .id(history.selectedVersion)
                    if history.selectedVersion != nil, history.selectedVersion != history.currentVersion {
                        Image(systemName: "lock")
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                            .help(L10n.summaryReadOnlyVersion)
                            .accessibilityLabel(L10n.summaryReadOnlyVersion)
                        if canPromote {
                            Button(L10n.summaryPromoteVersion, systemImage: "arrow.up.doc") {
                                guard let meetingID, let historyStore else { return }
                                Task {
                                    if let promoted = await history.promote(meetingID: meetingID, store: historyStore) {
                                        onPromoted(promoted)
                                    }
                                }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(history.document == nil || history.isPromoting)
                            .dahliaHoverHelp(label: L10n.summaryPromoteVersion)
                        }
                    }
                    if history.isUnavailable {
                        Button(L10n.retry, systemImage: "arrow.clockwise") { reload += 1 }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(history.isLoading)
                            .dahliaHoverHelp(label: L10n.retry)
                    }
                    if history.nextCursor != nil {
                        Button(L10n.loadMore) { loadMore += 1 }
                            .disabled(history.isLoading || history.isPromoting)
                    }
                    if history.isLoading || history.isPromoting { ProgressView().controlSize(.small) }
                }
            }
            if let error = history.error {
                HStack {
                    Text(error).foregroundStyle(.red)
                    Button(L10n.retry) { reload += 1 }
                }
            }
            if let displayedDocument, hasSummary || history.selectedVersion != nil {
                if history.selectedVersion != nil {
                    Text(displayedDocument.title).font(.dahliaTitle2)
                }
                SummaryDocumentView(
                    document: displayedDocument,
                    screenshotProvider: screenshot,
                    onOpenImage: openScreenshot,
                    transcriptTextProvider: transcriptText
                )
                .id(history.selectedVersion)
            } else if history.selectedVersion != nil, history.error == nil {
                ProgressView()
            } else if !hasSummary {
                ContentUnavailableView {
                    Label(L10n.summary, systemImage: "list.bullet.clipboard")
                } description: {
                    Text(L10n.noSummaryYet)
                }
            }
        }
        .padding(.horizontal, DahliaDesign.detailHorizontalPadding)
        .padding(.vertical, DahliaDesign.tabContentInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: document) {
            if hasSummary, showsHistory, let meetingID, let historyStore { await history.load(meetingID: meetingID, store: historyStore) }
        }
        .onChange(of: showsHistory) {
            history.selectedVersion = nil
            // Removing the folder changes neither the document nor the meeting, so the load task would not rerun.
            if showsHistory { reload += 1 }
        }
        .task(id: history.selectedVersion) {
            if let meetingID, let historyStore { await history.select(meetingID: meetingID, store: historyStore) }
        }
        .task(id: loadMore) {
            guard loadMore > 0, let meetingID, let historyStore else { return }
            await history.load(meetingID: meetingID, store: historyStore, more: true)
        }
        .task(id: reload) {
            guard reload > 0, let meetingID, let historyStore else { return }
            await history.load(meetingID: meetingID, store: historyStore)
            await history.select(meetingID: meetingID, store: historyStore)
        }
    }

    private func screenshot(for screenshotID: UUID) -> MeetingScreenshotRecord? {
        screenshotStore.records.first { $0.id == screenshotID }
    }
}
