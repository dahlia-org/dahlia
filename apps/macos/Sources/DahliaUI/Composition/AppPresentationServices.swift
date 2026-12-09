import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package protocol AppPresentationServices: AnyObject {
    var pi: PiApplicationServices { get }
    var providerAccounts: ProviderAccountDatabase { get }
    var databricksOAuth: DatabricksOAuthService { get }
    var imageProvider: ScreenshotContentProvider { get }
    var imageLoader: ScreenshotImageLoader { get }
    var packageSettings: PiPackageSettingsModel { get }
    var googleAccounts: GoogleProviderAccountsModel { get }
    var audioProcessMonitor: AudioProcessActivityMonitor { get }
    var windowOpener: MainWindowOpener { get }
    var notificationService: MeetingNotificationService { get }
    var liveCanvas: LiveCanvasCoordinator { get }
    var workspaceSettings: WorkspaceAISettingsModel { get }
    var tracingSettings: OTelSettingsModel { get }
    var runtimeContext: PiRuntimeContextCoordinator { get }
    var settings: AppSettings { get }
    var settingsTools: SettingsToolService { get }
    var calendarProviders: CalendarProviderCollection { get }
    var macCalendar: MacCalendarStore { get }
    var calendarSources: CalendarSourceCoordinator { get }
    var calendarReservations: CalendarAutoRecordingStore { get }
    var housekeeping: Housekeeping { get }
    var startup: AppStartupModel { get }
    var updater: any AppUpdating { get }
    var viewModel: RecordingStore { get }
    var sidebarViewModel: SidebarViewModel { get }
    var meetingDetectionService: MeetingDetectionService { get }
    var liveSubtitleOverlayService: LiveSubtitleOverlayService { get }
    var liveSubtitleOverlayCoordinator: LiveSubtitleOverlayCoordinator { get }
    var recordingCoordinator: MeetingLaunchCoordinator { get }
    var menuBarCalendarViewModel: MenuBarCalendarViewModel { get }
    var chatCoordinator: ChatCoordinator { get }
    var workspaceManagementModel: WorkspaceManagementModel { get }
    var mainWindowNavigation: MainWindowNavigation { get }
    var helpTimeline: DahliaWindowHeaderHelpTimeline { get }
    var recordingNotificationFeedback: MeetingNotificationFeedback { get }
    var appDatabase: AppDatabaseManager? { get }
    var searchIndexer: BackgroundJobWorker? { get }
}
