import DahliaRuntimeSupport
import SwiftUI

private struct MeetingActionsMenu: View {
    @ObservedObject var viewModel: CaptionViewModel
    let canEdit: Bool
    let onRename: () -> Void
    let onDelete: () -> Void
    let onDeleteCanvas: (() -> Void)?
    var showsCanvas = false

    private var canOpenSummary: Bool {
        viewModel.lastSummaryURL != nil || viewModel.currentSummaryGoogleFileURL != nil
    }

    var body: some View {
        Menu {
            if canEdit {
                Button(L10n.rename, systemImage: "pencil", action: onRename)
            }

            if canOpenSummary {
                SummaryOpenMenu(viewModel: viewModel)
            }

            if showsCanvas, let meetingID = viewModel.currentMeetingId {
                Button(L10n.copyCanvasLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MeetingCanvasLink.url(meetingID: meetingID).absoluteString, forType: .string)
                }
            }

            if canEdit {
                if viewModel.canStartOrResumeBatchTranscription {
                    Button(
                        viewModel.batchTranscriptionActionTitle,
                        systemImage: "waveform",
                        action: viewModel.presentAvailableBatchRetranscription
                    )
                } else if viewModel.canRetranscribeBatchAudio {
                    Button(
                        L10n.retranscribe,
                        systemImage: "arrow.clockwise",
                        action: viewModel.presentAvailableBatchRetranscription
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
                .disabled(viewModel.currentMeetingId == nil)
            }
        } label: {
            Label(L10n.actions, systemImage: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
    }
}

/// Keeps meeting tabs and meeting-wide actions in the detail navigation region at every window width.
struct MeetingDetailNavigationBar: View {
    @Binding var selection: DetailTab
    @ObservedObject var viewModel: CaptionViewModel
    let canEdit: Bool
    var showsCanvas = false
    let onRename: () -> Void
    let onDelete: () -> Void
    var onDeleteCanvas: (() -> Void)?

    private var showsActions: Bool {
        viewModel.hasDraftMeeting || viewModel.currentMeetingId != nil
    }

    var body: some View {
        HStack(spacing: 12) {
            DetailTabBar(
                selection: $selection,
                viewModel: viewModel,
                showsCanvas: showsCanvas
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
