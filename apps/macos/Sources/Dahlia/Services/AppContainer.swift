import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaRecordingWorkflow
import DahliaUI
import Foundation

/// Owns the prepared graph; scenes receive only their typed presentation scopes.
@MainActor
final class AppContainer {
    let runtime: RuntimePresentationScope
    let calendar: CalendarPresentationScope
    let recording: RecordingPresentationScope
    let navigation: NavigationPresentationScope
    let lifecycle: AppLifecycleCoordinator
    private let providers: AppProviderComposition
    private let services: AppRuntimeComposition
    private let overlay: LiveSubtitleOverlayCoordinator

    init(prepared: PreparedAppDatabase, preferences: PreferencesStore, startup: AppStartupModel) {
        let providers = AppProviderComposition(prepared: prepared, preferences: preferences)
        let services = AppRuntimeComposition(providers: providers, preferences: preferences)
        let runtime = services.presentation(providers: providers, preferences: preferences)
        self.providers = providers
        self.services = services
        self.runtime = runtime
        let windowOpener = MainWindowOpener()
        let mainNavigation = MainWindowNavigation(
            openMainWindow: { windowOpener.openMainWindow() },
            openMainWindowWithoutActivation: { windowOpener.openMainWindowWithoutActivation() },
            settingsDefaults: preferences.defaults
        )
        windowOpener.onOpenAgentLink = { [weak mainNavigation] in mainNavigation?.enqueueChatCommand(.agentLink($0)) }
        let sidebar = SidebarViewModel(mainWindowNavigation: mainNavigation, settings: runtime.settings)
        let chat = ChatCoordinator(service: runtime.pi.chat, settings: runtime.settings) { [weak mainNavigation] account, session, thread in
            mainNavigation?.bindChatThread(accountID: account, threadID: thread, sessionID: session)
        }
        let calendar = Self.makeCalendar(settings: runtime.settings, oauth: providers.oauth)
        self.calendar = calendar
        let tools = Self.makeSettingsTools(runtime: runtime, providers: providers, calendar: calendar, navigation: mainNavigation)
        runtime.settings.applyAppearance()
        let recording = Self.makeRecording(
            runtime: runtime, providers: providers, calendar: calendar, sidebar: sidebar, navigation: mainNavigation,
            chat: chat, windowOpener: windowOpener, startup: startup
        )
        self.recording = recording
        let workspace = WorkspaceManagementModel(workspaceSettings: runtime.workspaceSettings)
        navigation = NavigationPresentationScope(
            sidebarViewModel: sidebar, chatCoordinator: chat, workspaceManagementModel: workspace,
            mainWindowNavigation: mainNavigation, windowOpener: windowOpener, updater: AppUpdateController(), startup: startup,
            helpTimeline: DahliaWindowHeaderHelpTimeline(), recordingNotificationFeedback: MeetingNotificationFeedback()
        )
        overlay = LiveSubtitleOverlayCoordinator(
            viewModel: recording.viewModel, liveSubtitleOverlayService: LiveSubtitleOverlayService(preferences: preferences)
        )
        lifecycle = AppLifecycleCoordinator(
            runtime: runtime.pi.runtime, chat: runtime.pi.chat, databricksOAuth: providers.oauth, imageProvider: providers.images,
            workspaceSettings: runtime.workspaceSettings, tracingSettings: runtime.tracingSettings, runtimeContext: services.context,
            googleAccounts: runtime.googleAccounts, audioProcessMonitor: recording.audioProcessMonitor,
            housekeeping: Housekeeping(), settingsTools: tools, startup: startup,
            viewModel: recording.viewModel, sidebarViewModel: sidebar,
            settings: runtime.settings, calendarProviders: calendar.calendarProviders, macCalendar: calendar.macCalendar,
            calendarSources: calendar.calendarSources, calendarReservations: calendar.calendarReservations,
            meetingDetection: recording.meetingDetectionService, workspaceManagementModel: workspace, mainWindowNavigation: mainNavigation
        )
    }

    func makePresentation() -> AppPresentation {
        AppPresentation(
            runtime: runtime, calendar: calendar, recording: recording, navigation: navigation,
            database: { [lifecycle] in lifecycle.appDatabase }, indexer: { [lifecycle] in lifecycle.searchIndexer }
        )
    }

    private static func makeCalendar(settings: AppSettings, oauth: DatabricksOAuthService) -> CalendarPresentationScope {
        let providers = CalendarProviderCollection(
            preferences: settings.preferences, directory: oauth.directory,
            loadConnections: { try await CalendarProviderCollection.registeredConnections(oauth: oauth) },
            makeStore: { connection in
                CalendarProviderCollection.defaultStore(connection, resources: .application, preferences: settings.preferences, oauth: oauth)
            }
        )
        let mac = MacCalendarStore(preferences: settings.preferences, reportError: {
            ErrorReportingService.capture($0, context: ["source": "macCalendar"])
        })
        let sources = CalendarSourceCoordinator(stores: [providers, mac])
        return CalendarPresentationScope(
            calendarProviders: providers, macCalendar: mac, calendarSources: sources,
            calendarReservations: CalendarAutoRecordingStore(preferences: settings.preferences),
            menuBarCalendarViewModel: MenuBarCalendarViewModel(settings: settings, calendarSourceCoordinator: sources)
        )
    }

    private static func makeRecording(
        runtime: RuntimePresentationScope,
        providers: AppProviderComposition,
        calendar: CalendarPresentationScope,
        sidebar: SidebarViewModel,
        navigation: MainWindowNavigation,
        chat: ChatCoordinator,
        windowOpener: MainWindowOpener,
        startup: AppStartupModel
    ) -> RecordingPresentationScope {
        let liveCanvas = LiveCanvasCoordinator(service: runtime.pi.chat)
        let settings = runtime.settings
        let viewModel = RecordingFeatureComposition.makeStore(
            resources: .application, settings: settings, liveCanvas: liveCanvas,
            recordingActivity: runtime.pi.runtime.contextStore.recordingActivity, imageLoader: providers.imageLoader,
            openMainWindow: { windowOpener.openMainWindow() },
            recordingSessionController: RecordingSessionController(
                recognitionFactory: DefaultProgressiveRecognitionSessionFactory(errorReporter: ErrorReportingService()),
                recordingActivity: runtime.pi.runtime.contextStore.recordingActivity
            ),
            summaryGenerationRunner: SummaryService.runner(runtime: runtime.pi.runtime, contentProvider: providers.images)
        )
        let notifications = MeetingNotificationService(settings: settings)
        let audioMonitor = AudioProcessActivityMonitor()
        let detection = MeetingDetectionService(
            settings: settings, notificationService: notifications, calendarAutoRecordingStore: calendar.calendarReservations,
            calendarSourceCoordinator: calendar.calendarSources,
            meetingAudioActivityMonitor: MeetingAudioActivityMonitor(activityMonitor: audioMonitor)
        )
        let coordinator = MeetingLaunchCoordinator(
            viewModel: viewModel, sidebarViewModel: sidebar, mainWindowNavigation: navigation,
            onRecordingDidStart: {
                detection.recordingDidStart()
                if settings.liveCanvasEnabled, viewModel.savesSpeechWhileRecording,
                   let meetingID = viewModel.recordingMeetingId, let dbQueue = viewModel.details.documentDatabaseQueue,
                   let workspaceID = sidebar.currentWorkspace?.id {
                    liveCanvas.start(meetingID: meetingID, workspaceID: workspaceID, dbQueue: dbQueue, chatCoordinator: chat, fromStart: false)
                }
            },
            onRecordingDidStop: { detection.recordingDidStop() },
            meetingLinkOpener: MeetingLinkOpener(settings: settings), openMainWindow: { windowOpener.openMainWindow() },
            isAppReady: { startup.isReady && !startup.isTerminating }
        )
        return RecordingPresentationScope(
            viewModel: viewModel, recordingCoordinator: coordinator, meetingDetectionService: detection,
            notificationService: notifications, liveCanvas: liveCanvas, audioProcessMonitor: audioMonitor
        )
    }

    private static func makeSettingsTools(
        runtime: RuntimePresentationScope,
        providers: AppProviderComposition,
        calendar: CalendarPresentationScope,
        navigation: MainWindowNavigation
    ) -> SettingsToolService {
        let catalog = SettingsCatalog(
            settings: runtime.settings, workspaceSettings: runtime.workspaceSettings, packages: providers.packages,
            providerAccounts: providers.accounts,
            calendarSelection: {
                SettingsCatalog.calendarSelection(
                    providers: calendar.calendarProviders, macIDs: calendar.macCalendar.selectedCalendarIDs,
                    macEnabled: runtime.settings.values.isCalendarSourceEnabled(.macOS)
                )
            }
        )
        return SettingsToolService(
            runtime: runtime.pi.runtime, chat: runtime.pi.chat, catalog: catalog.entries,
            workspaceID: { runtime.workspaceSettings.workspaceID }, show: { entry, agent in
                if entry.page != nil {
                    SettingsUIRouter.open(entry, in: navigation)
                } else if let agent {
                    navigation.openAgent(agent, showsSettings: true)
                }
            }
        )
    }
}
