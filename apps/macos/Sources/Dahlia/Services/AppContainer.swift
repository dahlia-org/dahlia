import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaRecordingWorkflow
import DahliaUI
import Foundation

/// Constructs and retains the app's root service graph independently of its windows.
@MainActor
final class AppContainer: AppPresentationServices {
    var updater: any AppUpdating { updateController }
    var appDatabase: AppDatabaseManager? { lifecycle.appDatabase }
    var searchIndexer: BackgroundJobWorker? { lifecycle.searchIndexer }

    let helpTimeline = DahliaWindowHeaderHelpTimeline()
    let pi: PiApplicationServices
    let providerAccounts: ProviderAccountDatabase
    let databricksOAuth: DatabricksOAuthService
    let imageProvider: ScreenshotContentProvider
    let imageLoader: ScreenshotImageLoader
    let packageSettings: PiPackageSettingsModel
    let googleAccounts: GoogleProviderAccountsModel
    let audioProcessMonitor: AudioProcessActivityMonitor
    let windowOpener: MainWindowOpener
    let notificationService: MeetingNotificationService
    let liveCanvas: LiveCanvasCoordinator
    let workspaceSettings: WorkspaceAISettingsModel
    let tracingSettings: OTelSettingsModel
    let runtimeContext: PiRuntimeContextCoordinator
    let settings: AppSettings
    let settingsTools: SettingsToolService
    let calendarProviders: CalendarProviderCollection
    let macCalendar: MacCalendarStore
    let calendarSources: CalendarSourceCoordinator
    let calendarReservations: CalendarAutoRecordingStore
    let housekeeping: Housekeeping
    let lifecycle: AppLifecycleCoordinator
    let startup: AppStartupModel
    let updateController: AppUpdateController
    let viewModel: RecordingStore
    let sidebarViewModel: SidebarViewModel
    let meetingDetectionService: MeetingDetectionService
    let liveSubtitleOverlayService: LiveSubtitleOverlayService
    let liveSubtitleOverlayCoordinator: LiveSubtitleOverlayCoordinator
    let recordingCoordinator: MeetingLaunchCoordinator
    let menuBarCalendarViewModel: MenuBarCalendarViewModel
    let chatCoordinator: ChatCoordinator
    let workspaceManagementModel: WorkspaceManagementModel
    let mainWindowNavigation: MainWindowNavigation
    let recordingNotificationFeedback = MeetingNotificationFeedback()

    // Keep the composition graph and initialization order visible in one place.
    // swiftlint:disable:next function_body_length
    init(prepared: PreparedAppDatabase, preferences: PreferencesStore, startup: AppStartupModel) {
        let providerAccounts = ProviderAccountDatabase()
        providerAccounts.configure(prepared.database.dataStore)
        providerAccounts.directory.setDatabricksConnections(prepared.providerConnections)
        self.providerAccounts = providerAccounts
        let databricksOAuth = DatabricksOAuthService.browser(resources: .application, accounts: providerAccounts, preferences: preferences.access)
        self.databricksOAuth = databricksOAuth
        let imageProvider = ScreenshotContentProvider(errorReporter: ErrorReportingService())
        self.imageProvider = imageProvider
        let runtime = PiRuntimeService(preferences: preferences.access, oauth: databricksOAuth)
        let chat = ChatSessionEngine(runtime: runtime, databricksOAuth: databricksOAuth, prepareTranscriptInputs: {
            await LiveCanvasTranscript.attachingScreenshots($0, contentProvider: imageProvider)
        })
        self.pi = PiApplicationServices(runtime: runtime, chat: chat)
        let imageLoader = ScreenshotImageLoader(contentProvider: imageProvider)
        self.imageLoader = imageLoader
        let packages = PiPackageService(preferences: preferences.access)
        self.packageSettings = PiPackageSettingsModel(service: packages)
        let audioProcessMonitor = AudioProcessActivityMonitor()
        self.audioProcessMonitor = audioProcessMonitor
        let housekeeping = Housekeeping()
        self.housekeeping = housekeeping
        let tracingSettings = OTelSettingsModel(defaults: preferences.defaults, oauth: databricksOAuth, providerAccounts: providerAccounts)
        let contextStore = runtime.contextStore
        let runtimeContext = PiRuntimeContextCoordinator(
            databricksClient: databricksOAuth, service: runtime, contextStore: contextStore,
            refreshTracing: { _ = await tracingSettings.requestRefresh(reprepare: true) },
            refreshChats: { await chat.providerAccountsDidChange() }
        )
        let workspaceSettings = WorkspaceAISettingsModel(
            willActivateRuntime: { contextStore.prepareActivationIfNeeded() },
            providerAccountsDidChange: { try await runtimeContext.providerAccountsDidChange() },
            setupDefaults: preferences.defaults,
            activateRuntime: { _ in try await runtimeContext.activate() },
            databricksService: databricksOAuth, providerAccounts: providerAccounts
        )
        self.workspaceSettings = workspaceSettings
        self.tracingSettings = tracingSettings
        self.runtimeContext = runtimeContext
        let settings = AppSettings(
            workspaceAISettings: workspaceSettings, workspaceSelection: workspaceSettings.workspaceSelection,
            preferences: preferences, updateLocalization: L10n.setLanguage
        )
        let googleAccounts = GoogleProviderAccountsModel(
            resources: .application,
            preferences: preferences,
            worker: GoogleProviderAccountWorker(
                storage: .local(database: providerAccounts.current),
                pendingDisconnects: {
                    await preferences.read { GoogleSignInAdapter.pendingDisconnectAccountIDs(defaults: $0) }
                }
            ),
            directory: providerAccounts.directory
        )
        self.googleAccounts = googleAccounts
        let windowOpener = MainWindowOpener()
        let mainWindowNavigation = MainWindowNavigation(
            openMainWindow: { windowOpener.openMainWindow() },
            openMainWindowWithoutActivation: { windowOpener.openMainWindowWithoutActivation() },
            settingsDefaults: settings.preferences.defaults
        )
        let notificationService = MeetingNotificationService(settings: settings)
        let liveCanvas = LiveCanvasCoordinator(service: chat, openChatWindow: { windowOpener.openChatWindow(sessionID: $0) })
        self.windowOpener = windowOpener
        self.notificationService = notificationService
        self.liveCanvas = liveCanvas
        let calendarProviders = CalendarProviderCollection(
            preferences: settings.preferences,
            loadConnections: { try await CalendarProviderCollection.registeredConnections(oauth: databricksOAuth) },
            makeStore: { connection in
                CalendarProviderCollection.defaultStore(
                    connection,
                    resources: .application,
                    preferences: settings.preferences,
                    oauth: databricksOAuth
                )
            }
        )
        let macCalendar = MacCalendarStore(preferences: settings.preferences, reportError: {
            ErrorReportingService.capture($0, context: ["source": "macCalendar"])
        })
        let calendarSources = CalendarSourceCoordinator(stores: [calendarProviders, macCalendar])
        let calendarReservations = CalendarAutoRecordingStore(preferences: settings.preferences)
        let settingsTools = Self.makeSettingsTools(
            settings: settings, workspaceSettings: workspaceSettings, packages: packages, runtime: runtime, chat: chat,
            calendarProviders: calendarProviders, macCalendar: macCalendar, navigation: mainWindowNavigation, providerAccounts: providerAccounts
        )
        self.settingsTools = settingsTools
        self.settings = settings
        self.calendarProviders = calendarProviders
        self.macCalendar = macCalendar
        self.calendarSources = calendarSources
        self.calendarReservations = calendarReservations
        settings.applyAppearance()
        let updateController = AppUpdateController()
        let viewModel = RecordingStore(
            resources: .application,
            settings: settings, liveCanvas: liveCanvas, recordingActivity: runtime.contextStore.recordingActivity,
            imageLoader: imageLoader, openMainWindow: { windowOpener.openMainWindow() },
            recordingSessionController: RecordingSessionController(
                recognitionFactory: DefaultProgressiveRecognitionSessionFactory(errorReporter: ErrorReportingService()),
                recordingActivity: runtime.contextStore.recordingActivity
            ),
            summaryGenerationRunner: SummaryService.runner(runtime: runtime, contentProvider: imageProvider)
        )
        let sidebarViewModel = SidebarViewModel(mainWindowNavigation: mainWindowNavigation, settings: settings)
        let liveSubtitleOverlayService = LiveSubtitleOverlayService(preferences: settings.preferences)
        let meetingDetectionService = MeetingDetectionService(
            settings: settings, notificationService: notificationService, calendarAutoRecordingStore: calendarReservations,
            calendarSourceCoordinator: calendarSources,
            meetingAudioActivityMonitor: MeetingAudioActivityMonitor(activityMonitor: audioProcessMonitor)
        )
        let chatCoordinator = ChatCoordinator(service: chat, settings: settings)
        let recordingCoordinator = MeetingLaunchCoordinator(
            viewModel: viewModel,
            sidebarViewModel: sidebarViewModel,
            mainWindowNavigation: mainWindowNavigation,
            onRecordingDidStart: {
                meetingDetectionService.recordingDidStart()
                if settings.liveCanvasEnabled, viewModel.savesSpeechWhileRecording,
                   let meetingID = viewModel.recordingMeetingId, let dbQueue = viewModel.details.documentDatabaseQueue,
                   let workspaceID = sidebarViewModel.currentWorkspace?.id {
                    liveCanvas.start(
                        meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue,
                        chatCoordinator: chatCoordinator, fromStart: false
                    )
                }
            },
            onRecordingDidStop: {
                meetingDetectionService.recordingDidStop()
            },
            meetingLinkOpener: MeetingLinkOpener(settings: settings),
            openMainWindow: { windowOpener.openMainWindow() },
            isAppReady: { startup.isReady && !startup.isTerminating }
        )
        let menuBarCalendarViewModel = MenuBarCalendarViewModel(settings: settings, calendarSourceCoordinator: calendarSources)
        let liveSubtitleOverlayCoordinator = LiveSubtitleOverlayCoordinator(
            viewModel: viewModel,
            liveSubtitleOverlayService: liveSubtitleOverlayService
        )
        self.startup = startup
        self.updateController = updateController
        self.viewModel = viewModel
        self.sidebarViewModel = sidebarViewModel
        self.meetingDetectionService = meetingDetectionService
        self.liveSubtitleOverlayService = liveSubtitleOverlayService
        self.liveSubtitleOverlayCoordinator = liveSubtitleOverlayCoordinator
        self.recordingCoordinator = recordingCoordinator
        self.menuBarCalendarViewModel = menuBarCalendarViewModel
        self.chatCoordinator = chatCoordinator
        self.mainWindowNavigation = mainWindowNavigation
        let workspaceManagementModel = WorkspaceManagementModel(workspaceSettings: workspaceSettings)
        self.workspaceManagementModel = workspaceManagementModel
        lifecycle = AppLifecycleCoordinator(
            runtime: runtime, chat: chat, databricksOAuth: databricksOAuth, imageProvider: imageProvider,
            workspaceSettings: workspaceSettings,
            tracingSettings: tracingSettings, runtimeContext: runtimeContext,
            googleAccounts: googleAccounts, audioProcessMonitor: audioProcessMonitor, housekeeping: housekeeping, settingsTools: settingsTools,
            startup: startup,
            viewModel: viewModel,
            sidebarViewModel: sidebarViewModel,
            settings: settings, calendarProviders: calendarProviders, macCalendar: macCalendar,
            calendarSources: calendarSources, calendarReservations: calendarReservations, meetingDetection: meetingDetectionService,
            workspaceManagementModel: workspaceManagementModel, mainWindowNavigation: mainWindowNavigation
        )
    }

    private static func makeSettingsTools(
        settings: AppSettings,
        workspaceSettings: WorkspaceAISettingsModel,
        packages: PiPackageService,
        runtime: PiRuntimeService,
        chat: ChatSessionEngine,
        calendarProviders: CalendarProviderCollection,
        macCalendar: MacCalendarStore,
        navigation: MainWindowNavigation,
        providerAccounts: ProviderAccountDatabase
    ) -> SettingsToolService {
        let catalog = SettingsCatalog(
            settings: settings,
            workspaceSettings: workspaceSettings,
            packages: packages,
            providerAccounts: providerAccounts
        )
        return SettingsToolService(runtime: runtime, chat: chat, catalog: catalog.entries.filter { $0.id != "calendar.selection" } + [
            SettingsCatalog.calendarSelectionEntry(read: {
                SettingsCatalog.calendarSelection(
                    providers: calendarProviders, macIDs: macCalendar.selectedCalendarIDs,
                    macEnabled: settings.values.isCalendarSourceEnabled(.macOS)
                )
            }),
        ], workspaceID: { workspaceSettings.workspaceID }, show: { entry, agent in
            if entry.page != nil {
                SettingsUIRouter.open(entry, in: navigation)
            } else if let agent {
                navigation.openAgent(agent, showsSettings: true)
            }
        })
    }
}
