import AppKit
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI
import SwiftUI
@preconcurrency import UserNotifications

struct DahliaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var bootstrap: AppBootstrap

    init() {
        let preferences = PreferencesStore()
        L10n.setLanguage(PreferencesStore.appLanguage(defaults: preferences.defaults))
        _bootstrap = State(initialValue: AppBootstrap(preferences: preferences))
    }

    var body: some Scene {
        Window(L10n.dahlia, id: WindowID.main) {
            AppSceneHost(bootstrap: bootstrap, showsStartup: true) { $0.mainWindow }
                .task { await bootstrap.start(appDelegate: appDelegate) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: MainWindowMetrics.defaultWidth, height: MainWindowMetrics.defaultHeight)
        .defaultLaunchBehavior(.presented)
        .commands {
            AppSceneCommands(bootstrap: bootstrap)
        }

        WindowGroup(L10n.chat, id: WindowID.chat, for: ChatSessionID.self) { $sessionID in
            AppSceneHost(bootstrap: bootstrap) { $0.chatWindow(sessionID: $sessionID) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 620, height: 720)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commands { SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation) }

        WindowGroup(L10n.canvas, id: WindowID.canvas, for: UUID.self) { $meetingID in
            AppSceneHost(bootstrap: bootstrap) { $0.canvasWindow(meetingID: meetingID) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: MeetingCanvasWindowView.defaultSize.width, height: MeetingCanvasWindowView.defaultSize.height)
        .defaultWindowPlacement { _, context in
            WindowPlacement(size: MeetingCanvasWindowView.initialSize(in: context.defaultDisplay.visibleRect.size))
        }
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commands { SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation) }

        // The same default size as the Canvas window: its 16:9 content area fits one page exactly.
        WindowGroup(L10n.slides, id: WindowID.slides, for: UUID.self) { $artifactID in
            AppSceneHost(bootstrap: bootstrap) { $0.slidesWindow(artifactID: artifactID) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: MeetingCanvasWindowView.defaultSize.width, height: MeetingCanvasWindowView.defaultSize.height)
        .defaultWindowPlacement { _, context in
            WindowPlacement(size: MeetingCanvasWindowView.initialSize(in: context.defaultDisplay.visibleRect.size))
        }
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commands { SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation) }

        Window(L10n.audioRecognitionTest, id: WindowID.audioRecognitionTest) {
            AppSceneHost(bootstrap: bootstrap) { $0.microphoneWindow }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 720, height: 700)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commands { SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation) }

        Window(L10n.applicationLogs, id: WindowID.applicationLogs) {
            AppSceneHost(bootstrap: bootstrap) { $0.logsWindow }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 600)
        .windowResizability(.contentMinSize)
        .restorationBehavior(.disabled)
        .commands { SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation) }

        MenuBarExtra {
            AppSceneHost(bootstrap: bootstrap) { $0.menu }
        } label: {
            AppSceneHost(bootstrap: bootstrap) { $0.menuLabel }
        }
        .menuBarExtraStyle(.menu)
    }

}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private let launchEvents = AppLaunchEvents()
    var notificationService: MeetingNotificationService?
    var windowOpener: MainWindowOpener?
    func application(_: NSApplication, open urls: [URL]) {
        for url in urls {
            launchEvents.receive(.url(url))
        }
    }

    func connectServices(notificationService: MeetingNotificationService, windowOpener: MainWindowOpener) {
        self.notificationService = notificationService
        self.windowOpener = windowOpener
        notificationService.refreshCategories()
        launchEvents.connect { event in
            switch event {
            case let .url(url): windowOpener.handle(url)
            case let .notification(action, payload): notificationService.handleResponse(actionIdentifier: action, payload: payload)
            }
        }
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let payload = response.notification.request.content.userInfo[MeetingNotificationService.payloadKey] as? String
        await launchEvents.receive(.notification(action: action, payload: payload))
    }

    @MainActor private(set) static var hasMutationOwnership = false
    @MainActor var startup: AppStartupModel?
    @MainActor private(set) var isTerminating = false
    private var processLock: AdvisoryFileLock?
    @MainActor private var drainServices: (@MainActor () async -> String?)?
    @MainActor private var stopServices: (@MainActor () async -> Void)?

    @MainActor
    func installServiceShutdown(
        drain: @escaping @MainActor () async -> String?,
        stop: @escaping @MainActor () async -> Void
    ) {
        drainServices = drain
        stopServices = stop
    }

    @MainActor private var shutdown: ShutdownCoordinator?

    @MainActor
    private func shutdownCoordinator() -> ShutdownCoordinator {
        if let shutdown { return shutdown }
        let coordinator = ShutdownCoordinator(
            saveDocuments: { try await DocumentEditorModel.finishLocalSaves() },
            prepareStartup: { [weak self] in await self?.startup?.prepareForTermination() },
            drainServices: { [weak self] in await self?.drainServices?() },
            stopServices: { [weak self] in await self?.stopServices?() },
            stopRuntime: {},
            cancelTermination: { [weak self] in self?.startup?.cancelTermination() }
        )
        shutdown = coordinator
        return coordinator
    }

    func applicationWillFinishLaunching(_: Notification) {
        do {
            processLock = try AdvisoryFileLock.acquire(
                at: AppDatabaseManager.databaseURL
                    .deletingLastPathComponent()
                    .appending(path: ".process.lock")
            )
            Self.hasMutationOwnership = true
            AppLogger.setRemoteSink { message, level, category in
                OTelCollector.shared.recordLog(message, level: level, category: category)
            }
            ApplicationLogFile.shared.start()
            let info = Bundle.main.infoDictionary ?? [:]
            AppLogger(category: "App").notice(
                "Dahlia launched version=\(info["CFBundleShortVersionString"] ?? "unknown") " +
                    "build=\(info["CFBundleVersion"] ?? "unknown") pid=\(ProcessInfo.processInfo.processIdentifier) " +
                    "os=\(ProcessInfo.processInfo.operatingSystemVersionString)"
            )
        } catch AdvisoryFileLockError.alreadyLocked {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.anotherDahliaInstanceTitle
            alert.informativeText = L10n.anotherDahliaInstanceMessage
            alert.runModal()
            NSApplication.shared.terminate(nil)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            NSApplication.shared.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard Self.hasMutationOwnership else { return }
        UNUserNotificationCenter.current().delegate = self
        ApplicationDiagnostics.setScreenshotEventSink { event in
            switch event {
            case let .slowStage(stage, milliseconds):
                let stage: ErrorReportingService.AutomaticScreenshotStage = switch stage {
                case .fingerprint: .fingerprint
                case .encoding: .encoding
                case .persistence: .persistence
                }
                ErrorReportingService.recordSlowAutomaticScreenshotStage(stage, durationMilliseconds: milliseconds)
            case .streamRestart: ErrorReportingService.recordAutomaticScreenshotStreamRestart()
            }
        }
        ApplicationDiagnostics.setErrorSink { ErrorReportingService.capture($0, context: $1) }
        ApplicationDiagnostics.setUsageSink { UsageTelemetryService.shared.record($0) }
        ApplicationDiagnostics.setScreenshotSink { ErrorReportingService.recordScreenshotCollectionState(countBucket: $0, minimumWidthBucket: $1) }
        ApplicationDiagnostics.setResponsivenessSink { event in
            let monitor = MainActorHangMonitor.shared
            switch event {
            case let .mark(surface): monitor.mark(surface)
            case let .recording(active): monitor.setRecording(active)
            case let .webStall(surface): monitor.reportWebStall(surface)
            case let .latency(surface, start): monitor.recordLatency(surface, since: start)
            }
        }
        ErrorReportingService.start()
        MainActorHangMonitor.shared.start()
        UsageTelemetryService.shared.start()
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        Task {
            if let failure = await shutdownCoordinator().shutdown() {
                isTerminating = false
                sender.reply(toApplicationShouldTerminate: false)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.terminationPersistenceFailedTitle
                alert.informativeText = failure.message
                alert.runModal()
                return
            }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            windowOpener?.openMainWindow()
        }
        return true
    }
}
