import SwiftUI

package struct MainSidebarBottomArea: View {
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package let recordingCoordinator: MeetingLaunchCoordinator
    package var updateController: any AppUpdating
    package let onShowUnprocessedRecordings: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package var body: some View {
        ZStack(alignment: .bottom) {
            MainSidebarFooterView(
                updateController: updateController,
                unprocessedRecordingCount: sidebarViewModel.unprocessedRecordingItems.count,
                onShowUnprocessedRecordings: onShowUnprocessedRecordings
            )
            .disabled(!viewModel.canSwitchWorkspace)
            .accessibilityHidden(viewModel.isListening)

            if viewModel.isListening {
                RecordingStatusBar(
                    viewModel: viewModel,
                    sidebarViewModel: sidebarViewModel,
                    recordingCoordinator: recordingCoordinator
                )
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.isListening)
    }

}
