import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package struct RecordingPresentationScope {
    package let viewModel: RecordingStore
    package let recordingCoordinator: MeetingLaunchCoordinator
    package let meetingDetectionService: MeetingDetectionService
    package let notificationService: MeetingNotificationService
    package let liveCanvas: LiveCanvasCoordinator
    package let audioProcessMonitor: AudioProcessActivityMonitor

    package init(
        viewModel: RecordingStore,
        recordingCoordinator: MeetingLaunchCoordinator,
        meetingDetectionService: MeetingDetectionService,
        notificationService: MeetingNotificationService,
        liveCanvas: LiveCanvasCoordinator,
        audioProcessMonitor: AudioProcessActivityMonitor
    ) {
        self.viewModel = viewModel
        self.recordingCoordinator = recordingCoordinator
        self.meetingDetectionService = meetingDetectionService
        self.notificationService = notificationService
        self.liveCanvas = liveCanvas
        self.audioProcessMonitor = audioProcessMonitor
    }
}
