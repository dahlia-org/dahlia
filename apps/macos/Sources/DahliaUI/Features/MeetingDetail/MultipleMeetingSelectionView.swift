import DahliaFoundation
import SwiftUI

package struct MultipleMeetingSelectionView: View {
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package let onPresentSummaryGeneration: () -> Void
    @State private var pendingMeetingDeletion: MeetingDeletionRequest?

    package var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "checklist")
                .font(.system(size: DahliaTypography.size(offset: 28), weight: .regular))
                .foregroundStyle(DahliaDesign.secondaryTextColor)

            Text(L10n.selectedCount(sidebarViewModel.selectedMeetingIds.count))
                .font(.dahliaTitle2)

            HStack(spacing: 10) {
                Button(
                    L10n.regenerateSummaries,
                    systemImage: "sparkles",
                    action: onPresentSummaryGeneration
                )
                .buttonStyle(.dahlia(.primary))
                .disabled(
                    !sidebarViewModel.canEditCurrentWorkspace
                        || !viewModel.summaries.canRegenerateSummaries(meetingIds: sidebarViewModel.selectedMeetingIds)
                )

                Menu {
                    Button(L10n.noProject) {
                        let meetingIds = sidebarViewModel.selectedMeetingIds
                        Task { await sidebarViewModel.moveMeetings(ids: meetingIds, toProjectId: nil) }
                    }

                    Divider()

                    ForEach(sidebarViewModel.allProjectItems) { project in
                        Button(project.projectName) {
                            let meetingIds = sidebarViewModel.selectedMeetingIds
                            Task {
                                await sidebarViewModel.moveMeetings(ids: meetingIds, toProjectId: project.projectId)
                            }
                        }
                    }
                } label: {
                    Label(L10n.moveToProject, systemImage: "folder")
                }
                .disabled(!sidebarViewModel.canEditCurrentWorkspace)

                Button(role: .destructive) {
                    pendingMeetingDeletion = MeetingDeletionRequest(
                        meetingIds: sidebarViewModel.selectedMeetingIds,
                        meetingName: nil
                    )
                } label: {
                    Label(L10n.deleteCount(sidebarViewModel.selectedMeetingIds.count), systemImage: "trash")
                }
                .disabled(!sidebarViewModel.canEditCurrentWorkspace)

                Button(L10n.clear) {
                    guard viewModel.canChangeDisplayedMeeting else { return }
                    sidebarViewModel.clearMeetingSelection()
                }
                .disabled(!viewModel.canChangeDisplayedMeeting)
            }
            .buttonStyle(.dahlia())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .meetingDeletionConfirmation(request: $pendingMeetingDeletion) { meetingIds in
            sidebarViewModel.deleteMeetings(ids: meetingIds)
        }
    }

}
