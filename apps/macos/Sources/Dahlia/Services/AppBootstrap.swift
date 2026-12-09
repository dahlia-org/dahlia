import AppKit
import DahliaDomain
import DahliaFoundation
import DahliaUI
import Foundation
import Observation

/// Publishes the app only after durable preparation and service activation both succeed.
@MainActor
@Observable
final class AppBootstrap {
    typealias Preparation = @MainActor (PreferencesStore, AppStartupModel) async throws -> PreparedAppDatabase
    typealias Construction = @MainActor (PreparedAppDatabase, PreferencesStore, AppStartupModel) throws -> AppContainer

    let startup = AppStartupModel()
    private(set) var presentation: AppPresentation?
    @ObservationIgnored private var container: AppContainer?
    private let preferences: PreferencesStore
    private let ownsMutation: @MainActor () -> Bool
    private let prepare: Preparation
    private let construct: Construction

    init(
        preferences: PreferencesStore = PreferencesStore(),
        ownsMutation: @escaping @MainActor () -> Bool = { AppDelegate.hasMutationOwnership },
        prepare: @escaping Preparation = { preferences, startup in
            try await PreparedAppDatabase.prepare(preferences: preferences) { phase in startup.show(phase) }
        },
        construct: @escaping Construction = AppContainer.init
    ) {
        self.preferences = preferences
        self.ownsMutation = ownsMutation
        self.prepare = prepare
        self.construct = construct
    }

    func start(appDelegate: AppDelegate) async {
        appDelegate.startup = startup
        await startup.start(onReady: { [weak self] in self?.presentation?.finishLaunching() }) { [self] in
            let interval = ApplicationDiagnostics.performance.beginInterval("AppStartup")
            defer { ApplicationDiagnostics.performance.endInterval("AppStartup", interval) }
            guard ownsMutation() else { throw CocoaError(.fileLocking) }
            let prepared = try await prepare(preferences, startup)
            guard !startup.isTerminating else { return nil }
            let container = try construct(prepared, preferences, startup)
            let presentation = container.makePresentation()
            let warning = try await container.lifecycle.initialize(appDelegate: appDelegate, prepared: prepared) { workspace in
                _ = presentation.openWorkspace(workspace)
            }
            guard !startup.isTerminating else { return warning }
            appDelegate.connectServices(notificationService: container.recording.notificationService, windowOpener: container.navigation.windowOpener)
            self.container = container
            self.presentation = presentation
            return warning
        }
    }
}
