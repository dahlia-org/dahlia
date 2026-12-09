import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI
import Foundation
import Observation

/// Owns launch-time service activation and runtime resources after durable database preparation.
@MainActor
@Observable
final class AppLifecycleCoordinator {
    private(set) var appDatabase: AppDatabaseManager?
    private(set) var imageBroker: DahliaImageBrokerServer?
    private(set) var searchIndexer: BackgroundJobWorker?
    private var credentialCleanup: Task<Void, Never>?
    private let runtime: PiRuntimeService
    private let chat: ChatSessionEngine
    private let databricksOAuth: DatabricksOAuthService
    private let imageProvider: ScreenshotContentProvider
    private let workspaceSettings: WorkspaceAISettingsModel
    private let tracingSettings: OTelSettingsModel
    private let runtimeContext: PiRuntimeContextCoordinator
    private let googleAccounts: GoogleProviderAccountsModel
    private let audioProcessMonitor: AudioProcessActivityMonitor
    private let settingsTools: SettingsToolService
    private let housekeeping: Housekeeping
    private let settings: AppSettings
    private let calendarProviders: CalendarProviderCollection
    private let macCalendar: MacCalendarStore
    private let calendarSources: CalendarSourceCoordinator
    private let calendarReservations: CalendarAutoRecordingStore
    private let meetingDetection: MeetingDetectionService
    private let startup: AppStartupModel
    private let viewModel: RecordingStore
    private let sidebarViewModel: SidebarViewModel
    private let workspaceManagementModel: WorkspaceManagementModel
    private let mainWindowNavigation: MainWindowNavigation

    init(
        runtime: PiRuntimeService,
        chat: ChatSessionEngine,
        databricksOAuth: DatabricksOAuthService,
        imageProvider: ScreenshotContentProvider,
        workspaceSettings: WorkspaceAISettingsModel,
        tracingSettings: OTelSettingsModel,
        runtimeContext: PiRuntimeContextCoordinator,
        googleAccounts: GoogleProviderAccountsModel,
        audioProcessMonitor: AudioProcessActivityMonitor,
        housekeeping: Housekeeping,
        settingsTools: SettingsToolService,
        startup: AppStartupModel,
        viewModel: RecordingStore,
        sidebarViewModel: SidebarViewModel,
        settings: AppSettings,
        calendarProviders: CalendarProviderCollection,
        macCalendar: MacCalendarStore,
        calendarSources: CalendarSourceCoordinator,
        calendarReservations: CalendarAutoRecordingStore,
        meetingDetection: MeetingDetectionService,
        workspaceManagementModel: WorkspaceManagementModel,
        mainWindowNavigation: MainWindowNavigation
    ) {
        self.runtime = runtime
        self.chat = chat
        self.databricksOAuth = databricksOAuth
        self.imageProvider = imageProvider
        self.workspaceSettings = workspaceSettings
        self.tracingSettings = tracingSettings
        self.runtimeContext = runtimeContext
        self.googleAccounts = googleAccounts
        self.audioProcessMonitor = audioProcessMonitor
        self.settingsTools = settingsTools
        self.housekeeping = housekeeping
        self.settings = settings
        self.calendarProviders = calendarProviders
        self.macCalendar = macCalendar
        self.calendarSources = calendarSources
        self.calendarReservations = calendarReservations
        self.meetingDetection = meetingDetection
        self.startup = startup
        self.viewModel = viewModel
        self.sidebarViewModel = sidebarViewModel
        self.workspaceManagementModel = workspaceManagementModel
        self.mainWindowNavigation = mainWindowNavigation
    }

    private func stopServices() async {
        credentialCleanup?.cancel()
        await credentialCleanup?.value
        credentialCleanup = nil
        await housekeeping.stop()
        await viewModel.stopSummaryWorkForTermination()
        await tracingSettings.stop()
        await meetingDetection.stop()
        await audioProcessMonitor.stopMonitoring()
        calendarProviders.stop()
        macCalendar.stop()
        await calendarSources.stop()
        await chat.stopRecordingActivityObservation()
        await runtime.shutdown()
        await imageProvider.stop()
        imageBroker?.stop()
        await searchIndexer?.stop()
    }

    func initialize(
        appDelegate: AppDelegate,
        prepared: PreparedAppDatabase,
        openWorkspace: @MainActor (WorkspaceRecord) -> Void
    ) async throws -> String? {
        guard AppDelegate.hasMutationOwnership else {
            throw CocoaError(.fileLocking)
        }
        appDelegate.installServiceShutdown(
            drain: { [weak viewModel] in await viewModel?.prepareForTermination() },
            stop: { [self] in await stopServices() }
        )
        do {
            return try await measure("InitializeServices") {
                try await initializeServices(prepared: prepared, openWorkspace: openWorkspace)
            }
        } catch {
            await stopServices()
            throw error
        }
    }

    private func measure<Value>(_ name: StaticString, _ operation: () async throws -> Value) async rethrows -> Value {
        let interval = ApplicationDiagnostics.performance.beginInterval(name)
        defer { ApplicationDiagnostics.performance.endInterval(name, interval) }
        return try await operation()
    }

    private func initializeServices(prepared: PreparedAppDatabase, openWorkspace: @MainActor (WorkspaceRecord) -> Void) async throws -> String? {
        let db = prepared.database
        let restoreOutcome = prepared.restoreOutcome
        settings.restoreState.outcome = restoreOutcome
        startup.show(.loadingWorkspaces)
        calendarReservations.activateAfterAccountMigration()
        await measure("ActivateGoogleAccounts") { await googleAccounts.activate() }
        tracingSettings.start()
        await measure("ActivateCalendarProviders") { await calendarProviders.activateAfterAccountMigration() }
        DatabricksOAuthStorage.removeLegacyConnections(defaults: settings.preferences.defaults)
        // Accounts are in the database now; listeners such as the Google Calendar proxy re-read them.
        NotificationCenter.default.post(DatabricksConnectionsChanged())
        calendarSources.configure(dbQueue: db.dataStore)
        try? await measure("CompactScreenshotStorage") { try await ScreenshotStorageMaintenance.compactAtStartup(dbQueue: db.dataStore) }
        appDatabase = db
        await measure("ConfigureImageProvider") { await imageProvider.configure(dbQueue: db.dataStore, preferences: settings.preferences) }
        await chat.configureNativeTools(settings: settingsTools, prepareTranscriptInputs: { [imageProvider] in
            await LiveCanvasTranscript.attachingScreenshots($0, contentProvider: imageProvider)
        }, calendarSnapshot: { [settings, calendarProviders, macCalendar] in
            await AgentCalendarSnapshot.current(providers: calendarProviders, macCalendar: macCalendar, preferences: settings.preferences)
        })
        let workspaceAISettings = workspaceSettings
        workspaceAISettings.configure(dbQueue: db.dataStore)
        try await measure("ConfigureChatHistory") { try await chat.configureHistory(dbQueue: db.dataStore) }
        credentialCleanup = Task { await GoogleSignInAdapter.deleteRetiredCredentials() }
        await housekeeping.start([
            .init(name: "agentLearning", everyTicks: 1) { [chat] in await chat.drainLearningWork() },
            .init(name: "skillCurator", everyTicks: 60, firstTick: 2) { [chat] in await chat.learning.maybeRunCurator() },
            .init(name: "systemRunRetention", everyTicks: 24 * 60, firstTick: 2) { [chat] in await chat.learning.pruneSystemRuns() },
            .init(name: "alwaysOn", everyTicks: 1, firstTick: 1) { [chat] in await chat.orchestrator.drainAlwaysOn() },
        ])
        await measure("ConfigureRuntimeContext") { await runtimeContext.configure(dbQueue: db.dataStore) }
        do {
            try await workspaceAISettings.inheritLocalAccountSettings(from: db.dataStore)
            try await MeetingRepository(dbQueue: db.dataStore)
                .backfillWorkspaceAISettings(WorkspaceAISettingsLegacyValues(settings: settings))
            try await workspaceAISettings.inheritAccountInferenceSettings(from: db.dataStore)
        } catch {
            ErrorReportingService.capture(error, context: ["source": "workspaceAISettingsBackfill"])
        }
        do {
            let imageBroker = DahliaImageBrokerServer(dbQueue: db.dataStore, contentProvider: imageProvider)
            try imageBroker.start()
            self.imageBroker = imageBroker
        } catch {
            ErrorReportingService.capture(error, context: ["source": "dahliaImageBroker"])
        }
        let searchIndexer = BackgroundJobWorker(
            dbQueue: db.dataStore,
            screenshotAnalyzer: ScreenshotAnalysisService(runtime: runtime, contentProvider: imageProvider),
            preferences: settings.preferences.access
        )
        self.searchIndexer = searchIndexer
        await measure("StartSearchIndexer") { await searchIndexer.start() }
        sidebarViewModel.setAppDatabase(db)
        viewModel.batch.configureBatchTranscription(dbQueue: db.dataStore) { [weak sidebarViewModel] in
            await sidebarViewModel?.refreshUnprocessedRecordings()
        }

        let warning = AppStartupModel.restoreWarning(restoreOutcome)
        guard startup.beginWorkspaceLoading() else { return warning }
        await measure("ConfigureWorkspaces") { await workspaceManagementModel.configure(appDatabase: db) }
        guard !Task.isCancelled else { return warning }
        let setupVersion = settings.preferences.value(for: SetupTourPresentationPolicy.userDefaultsKey, default: 0)
        let setupProgressExists = setupVersion < SetupTourPresentationPolicy.currentVersion
            && settings.preferences.read { SetupTourPresentationPolicy.hasSavedProgress(in: $0) }
        if !setupProgressExists,
           let workspace = await workspaceManagementModel.resolveExistingStartupWorkspace(appDatabase: db) {
            guard !Task.isCancelled else { return warning }
            openWorkspace(workspace)
        } else if SetupTourPresentationPolicy.shouldPresentAutomatically(
            storedVersion: setupVersion,
            hasLoadedWorkspaces: workspaceManagementModel.hasLoadedWorkspaces,
            hasRegisteredWorkspaces: !workspaceManagementModel.workspaces.isEmpty,
            hasSavedProgress: setupProgressExists
        ), !Task.isCancelled {
            mainWindowNavigation.presentInitialSetupTour()
        }
        return warning
    }

}
