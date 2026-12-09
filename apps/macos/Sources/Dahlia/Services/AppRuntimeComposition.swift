import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import DahliaUI

/// The one runtime graph shared by every scene, with app-owned adapters and settings activation.
@MainActor
struct AppRuntimeComposition {
    let pi: PiApplicationServices
    let settings: AppSettings
    let workspaceSettings: WorkspaceAISettingsModel
    let tracingSettings: OTelSettingsModel
    let context: PiRuntimeContextCoordinator

    init(providers: AppProviderComposition, preferences: PreferencesStore) {
        let runtime = PiRuntimeService(preferences: preferences.access, oauth: providers.oauth)
        let images = providers.images
        let chat = ChatSessionEngine(runtime: runtime, databricksOAuth: providers.oauth, prepareTranscriptInputs: {
            await LiveCanvasTranscript.attachingScreenshots($0, contentProvider: images)
        })
        pi = PiApplicationServices(runtime: runtime, chat: chat)
        let tracing = OTelSettingsModel(defaults: preferences.defaults, oauth: providers.oauth, providerAccounts: providers.accounts)
        tracingSettings = tracing
        let contextStore = runtime.contextStore
        let context = PiRuntimeContextCoordinator(
            databricksClient: providers.oauth, service: runtime, contextStore: contextStore,
            refreshTracing: { _ = await tracing.requestRefresh(reprepare: true) },
            refreshChats: { await chat.providerAccountsDidChange() }
        )
        self.context = context
        let workspaceSettings = WorkspaceAISettingsModel(
            willActivateRuntime: { contextStore.prepareActivationIfNeeded() },
            providerAccountsDidChange: { try await context.providerAccountsDidChange() },
            setupDefaults: preferences.defaults,
            activateRuntime: { _ in try await context.activate() },
            databricksService: providers.oauth, providerAccounts: providers.accounts
        )
        self.workspaceSettings = workspaceSettings
        settings = AppSettings(
            workspaceAISettings: workspaceSettings, workspaceSelection: workspaceSettings.workspaceSelection,
            preferences: preferences, updateLocalization: L10n.setLanguage
        )
    }

    func presentation(providers: AppProviderComposition, preferences: PreferencesStore) -> RuntimePresentationScope {
        let googleAccounts = GoogleProviderAccountsModel(
            resources: .application, preferences: preferences,
            worker: GoogleProviderAccountWorker(
                storage: .local(database: providers.accounts.current),
                pendingDisconnects: {
                    await preferences.read { GoogleSignInAdapter.pendingDisconnectAccountIDs(defaults: $0) }
                }
            ),
            directory: providers.accounts.directory
        )
        return RuntimePresentationScope(
            pi: pi, settings: settings, workspaceSettings: workspaceSettings, tracingSettings: tracingSettings,
            googleAccounts: googleAccounts, packageSettings: providers.packageSettings, imageLoader: providers.imageLoader
        )
    }
}
