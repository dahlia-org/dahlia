import DahliaFoundation
import SwiftUI

private struct MeetingActionsMenu: View {
    @Bindable var viewModel: RecordingStore
    package let canEdit: Bool
    package let onRename: () -> Void
    package let onDelete: () -> Void
    package let onDeleteCanvas: (() -> Void)?
    package var showsCanvas = false

    private var canOpenSummary: Bool {
        viewModel.summaries.lastSummaryURL != nil || viewModel.summaries.currentSummaryGoogleFileURL != nil
    }

    package var body: some View {
        Menu {
            if canEdit {
                Button(L10n.rename, systemImage: "pencil", action: onRename)
            }

            if canOpenSummary {
                SummaryOpenMenu(viewModel: viewModel)
            }

            if showsCanvas, let meetingID = viewModel.details.currentMeetingId {
                Button(L10n.copyCanvasLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MeetingCanvasLink.url(meetingID: meetingID).absoluteString, forType: .string)
                }
            }

            if canEdit {
                if viewModel.batch.canStartOrResumeBatchTranscription {
                    Button(
                        viewModel.batch.batchTranscriptionActionTitle,
                        systemImage: "waveform",
                        action: viewModel.batch.presentAvailableBatchRetranscription
                    )
                } else if viewModel.batch.canRetranscribeBatchAudio {
                    Button(
                        L10n.retranscribe,
                        systemImage: "arrow.clockwise",
                        action: viewModel.batch.presentAvailableBatchRetranscription
                    )
                }

                Divider()

                if let onDeleteCanvas {
                    Button(role: .destructive, action: onDeleteCanvas) {
                        Label(L10n.deleteCanvas, systemImage: "rectangle.on.rectangle.slash")
                    }
                }

                Button(role: .destructive, action: onDelete) {
                    Label(L10n.delete, systemImage: "trash")
                }
                .disabled(viewModel.details.currentMeetingId == nil)
            }
        } label: {
            Label(L10n.actions, systemImage: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
    }
}

/// Keeps meeting tabs and meeting-wide actions in the detail navigation region at every window width.
package struct MeetingDetailNavigationBar: View {
    @Binding var selection: DetailTab
    @Bindable var viewModel: RecordingStore
    package let canEdit: Bool
    package var showsCanvas = false
    package let onRename: () -> Void
    package let onDelete: () -> Void
    package var onDeleteCanvas: (() -> Void)?

    private var showsActions: Bool {
        viewModel.details.hasDraftMeeting || viewModel.details.currentMeetingId != nil
    }

    package var body: some View {
        HStack(spacing: 12) {
            DetailTabBar(
                selection: $selection,
                viewModel: viewModel
            )

            Spacer(minLength: 0)

            if showsActions {
                MeetingActionsMenu(
                    viewModel: viewModel,
                    canEdit: canEdit,
                    onRename: onRename,
                    onDelete: onDelete,
                    onDeleteCanvas: showsCanvas ? onDeleteCanvas : nil,
                    showsCanvas: showsCanvas
                )
                .controlSize(.regular)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}
