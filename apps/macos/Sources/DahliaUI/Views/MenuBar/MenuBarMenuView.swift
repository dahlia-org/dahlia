import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MenuBarMenuView: View {
    package let recordingCoordinator: MeetingLaunchCoordinator
    package let calendarViewModel: MenuBarCalendarViewModel
    package let mainWindowNavigation: MainWindowNavigation

    @State private var recordingState: MenuBarRecordingState
    @Environment(AppSettings.self) private var settings

    package init(
        viewModel: RecordingStore,
        recordingCoordinator: MeetingLaunchCoordinator,
        calendarViewModel: MenuBarCalendarViewModel,
        mainWindowNavigation: MainWindowNavigation
    ) {
        self.recordingCoordinator = recordingCoordinator
        self.calendarViewModel = calendarViewModel
        self.mainWindowNavigation = mainWindowNavigation
        _recordingState = State(initialValue: MenuBarRecordingState(viewModel: viewModel))
    }

    package var body: some View {
        VStack {
            if settings.menuBarCalendarEnabled {
                MenuBarCalendarSectionView(
                    agenda: calendarViewModel.agenda,
                    now: calendarViewModel.currentDate,
                    canStartRecording: recordingState.canBeginRecording
                        && recordingCoordinator.canStartNewMeeting,
                    onJoinAndRecordEvent: joinAndRecordEvent,
                    onJoinEvent: joinEvent,
                    onShowEventInCalendar: showEventInCalendar,
                    onOpenCalendarSettings: openCalendarSettings
                )

                Divider()
            }

            MenuBarRecordingControls(
                state: recordingState,
                recordingCoordinator: recordingCoordinator
            )

            Divider()

            MenuBarAppActionsView(mainWindowNavigation: mainWindowNavigation)
        }
    }

    private func joinAndRecordEvent(_ event: CalendarEvent) {
        recordingCoordinator.joinCalendarEventAndStartRecording(event)
    }

    private func joinEvent(_ event: CalendarEvent) {
        recordingCoordinator.openMeetingLink(for: event)
    }

    private func showEventInCalendar(_ event: CalendarEvent) {
        guard let eventURL = event.url else { return }
        NSWorkspace.shared.open(eventURL)
    }

    private func openCalendarSettings(_ category: SettingsCategory) {
        mainWindowNavigation.openSettings(category: category)
    }
}
