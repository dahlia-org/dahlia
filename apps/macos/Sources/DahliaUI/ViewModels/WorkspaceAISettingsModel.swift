import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation
import os

@MainActor
@Observable
package final class WorkspaceAISettingsModel {
    package let workspaceSelection: WorkspaceSelection

    package private(set) var workspaceID: UUID?

    /// Provider selection belongs to the Local account on this Mac.
    package var localProvider: AIAccountProvider {
        didSet { persistLocalAccountSettingsIfChanged(oldValue, localProvider) }
    }

    /// Kept for released settings; it no longer chooses a Databricks connection.
    package var databricksProfile: String {
        didSet { persistLocalAccountSettingsIfChanged(oldValue, databricksProfile) }
    }

    /// Connected Databricks workspaces, oldest first: provider accounts of the app's account, owning no workspace.
    package private(set) var databricksConnections: [DatabricksConnection] = []
    package private(set) var pendingDatabricksSignOut: DatabricksConnection?

    /// Bumped when Omnigent's connection changes, so views reading `omnigentConnectionID` update.
    private var omnigentRevision = 0

    /// The Databricks connection Omnigent is on for, while it is connected.
    package var omnigentConnectionID: UUID? {
        _ = omnigentRevision
        return OmnigentService.connectionID(preferences: setupPreferences, connections: databricksConnections.map(\.id))
    }

    package func setOmnigentConnectionID(_ id: UUID?) {
        OmnigentService.setConnectionID(id, preferences: setupPreferences)
        omnigentRevision += 1
    }

    package var generationSettings = WorkspaceGenerationSettings() {
        didSet { persistIfChanged(oldValue, generationSettings, persistsWorkspace: oldValue.outputLanguage != generationSettings.outputLanguage) }
    }

    package var summaryModelID: String {
        get { generationSettings.local.model }
        set { generationSettings.local.model = newValue }
    }

    package var summaryReasoningEffort: String {
        get { generationSettings.local.reasoningEffort }
        set { generationSettings.local.reasoningEffort = newValue }
    }

    package var chatModelID: String { didSet { persistIfChanged(oldValue, chatModelID) } }
    package var chatReasoningEffort: String { didSet { persistIfChanged(oldValue, chatReasoningEffort) } }
    package private(set) var isSwitchingRuntime = false
    package private(set) var errorMessage: String?

    @ObservationIgnored private var dbQueue: (any WriteDatabase)?
    @ObservationIgnored private var workspaceObservation: StoreObservationToken?
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var activationGeneration = 0
    @ObservationIgnored private var activationIsCurrent = OSAllocatedUnfairLock(initialState: false)
    @ObservationIgnored private var persistenceGeneration = 0
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var runtimeTask: Task<Bool, Never>?
    @ObservationIgnored private let setupPreferences: PreferencesAccess
    @ObservationIgnored private let willActivateRuntime: @MainActor () -> Void
    @ObservationIgnored private let providerAccountsDidChange: @Sendable () async throws -> Void
    @ObservationIgnored private let activateRuntime: @Sendable (WorkspaceAISettingsSnapshot) async throws -> Void
    @ObservationIgnored let providerAccounts: ProviderAccountDatabase
    @ObservationIgnored let databricksService: DatabricksOAuthService
    @ObservationIgnored private var databricksObserver: MainActorNotificationObservation<DatabricksConnectionsChanged>?

    package init(
        workspaceSelection: WorkspaceSelection = WorkspaceSelection(),
        willActivateRuntime: @escaping @MainActor () -> Void = {},
        providerAccountsDidChange: @escaping @Sendable () async throws -> Void = {},
        setupDefaults: UserDefaults? = nil,
        activateRuntime: @escaping @Sendable (WorkspaceAISettingsSnapshot) async throws -> Void = { _ in },
        databricksService: DatabricksOAuthService = .browser(),
        providerAccounts: ProviderAccountDatabase = ProviderAccountDatabase()
    ) {
        let setupDefaults = setupDefaults ?? PreferencesStore().defaults
        self.workspaceSelection = workspaceSelection
        let setupPreferences = PreferencesAccess(defaults: setupDefaults)
        self.setupPreferences = setupPreferences
        self.willActivateRuntime = willActivateRuntime
        self.providerAccountsDidChange = providerAccountsDidChange
        self.activateRuntime = activateRuntime
        self.databricksService = databricksService
        self.providerAccounts = providerAccounts
        let localSettings = setupPreferences.localAccountAISettings
        let restoresSetupDraft = !setupPreferences.hasMigratedLocalAccountAISettings
            && SetupTourPresentationPolicy.hasSavedProgress(in: setupPreferences)
        if restoresSetupDraft {
            localProvider = SetupTourPresentationPolicy.restoredProvider(in: setupPreferences) ?? localSettings.provider
            databricksProfile = SetupTourPresentationPolicy.restoredDatabricksProfile(in: setupPreferences)
        } else {
            localProvider = localSettings.provider
            databricksProfile = localSettings.databricksProfile
        }
        chatModelID = ""
        chatReasoningEffort = ReasoningEffortOption.defaultValue
        databricksObserver = MainActorNotificationObservation(message: DatabricksConnectionsChanged.self) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.reloadDatabricksConnections()
                // The app's one account uses every connection, so adding or removing one changes its providers.
                do {
                    try await self.providerAccountsDidChange()
                } catch is CancellationError {
                    // A newer provider change owns the refresh.
                } catch {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    package var snapshot: WorkspaceAISettingsSnapshot? {
        guard let workspaceID else { return nil }
        return snapshot(for: workspaceID)
    }

    package func snapshot(for workspaceID: UUID) -> WorkspaceAISettingsSnapshot {
        WorkspaceAISettingsSnapshot(
            workspaceID: workspaceID,
            localProvider: localProvider,
            databricksProfile: databricksProfile,
            generationSettings: workspaceID == self.workspaceID ? generationSettings : WorkspaceGenerationSettings(),
            chatModelID: chatModelID,
            chatReasoningEffort: chatReasoningEffort
        )
    }

    package func generationSettings(for workspace: WorkspaceRecord) -> WorkspaceGenerationSettings {
        setupPreferences.inferenceSettings(for: workspace)
            .generationSettings(outputLanguage: workspace.generationSettings.outputLanguage)
    }

    package var localAccountSettings: LocalAccountAISettings {
        LocalAccountAISettings(provider: localProvider, databricksProfile: databricksProfile)
    }

    package func configure(dbQueue: any WriteDatabase) {
        self.dbQueue = dbQueue
        observeWorkspace()
        Task { await reloadDatabricksConnections() }
    }

    /// Lists the connected Databricks workspaces with their user and workspace ID. A removed account's workspaces
    /// return to the Local Account through the `accounts` foreign key.
    package func reloadDatabricksConnections() async {
        let service = databricksService
        guard let connections = try? await service.connections() else { return }
        databricksConnections = connections
        for connection in connections where connection.email == nil {
            guard let identified = try? await service.identifiedConnection(id: connection.id),
                  let index = databricksConnections.firstIndex(where: { $0.id == identified.id }) else { continue }
            databricksConnections[index] = identified
        }
    }

    /// Names a Databricks connection; only its display changes, never its provider ID or sign-in.
    package func renameDatabricksConnection(_ connectionID: UUID, to name: String?) async {
        do {
            try await databricksService.rename(connectionID: connectionID, to: name)
            await reloadDatabricksConnections()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Asks to remove a Databricks connection, a provider account of the app's account.
    package func requestDatabricksSignOut(connectionID: UUID) {
        pendingDatabricksSignOut = databricksConnections.first { $0.id == connectionID }
    }

    package func cancelDatabricksSignOut() {
        pendingDatabricksSignOut = nil
    }

    /// Removes only the confirmed connection. The account keeps its history and settings; only the connection's
    /// models, MCP services, and calendar go.
    package func confirmDatabricksSignOut() async {
        guard let connectionID = pendingDatabricksSignOut?.id else { return }
        pendingDatabricksSignOut = nil
        do {
            try await databricksService.remove(connectionID: connectionID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The app's account workspace to open, created on first use so the account always has one.
    package func accountWorkspace() async -> WorkspaceRecord? {
        guard let dbQueue else { return nil }
        var created = WorkspaceRecord(
            id: .v7(), path: nil, name: WorkspaceManagementModel.initialWorkspaceName, createdAt: .now, lastOpenedAt: .distantPast
        )
        snapshot(for: created.id).applyAISettings(to: &created)
        do {
            return try await MeetingRepository(dbQueue: dbQueue).accountWorkspace(creating: created)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    package func inheritLocalAccountSettings(from dbQueue: any WriteDatabase) async throws {
        guard !setupPreferences.hasMigratedLocalAccountAISettings else { return }
        let previousWorkspace = try await MeetingRepository(dbQueue: dbQueue).fetchLatestLocalAccountWorkspace()
        isApplying = true
        if let previousWorkspace, previousWorkspace.aiSettingsBackfilled {
            localProvider = previousWorkspace.localProvider
            databricksProfile = previousWorkspace.databricksProfile
        }
        isApplying = false
        setupPreferences.localAccountAISettings = localAccountSettings
    }

    package func inheritAccountInferenceSettings(from dbQueue: any WriteDatabase) async throws {
        let workspaces = try await WorkspaceReadStore(database: dbQueue).allWorkspacesForSettings()
        // The account's settings come from the workspace opened last.
        guard !setupPreferences.hasSavedLocalInferenceSettings, let workspace = workspaces.first else { return }
        setupPreferences.saveLocalInferenceSettings(setupPreferences.inferenceSettings(for: workspace))
    }

    package func activate(workspace: WorkspaceRecord) {
        activationIsCurrent.withLock { $0 = false }
        activationIsCurrent = OSAllocatedUnfairLock(initialState: true)
        activationGeneration += 1
        errorMessage = nil
        apply(WorkspaceAISettingsSnapshot(workspace: workspace, localAccountSettings: localAccountSettings, preferences: setupPreferences))
        if let snapshot { saveAccountSettings(snapshot) }
        observeWorkspace()
        scheduleRuntimeActivation()
    }

    package func clear() {
        activationIsCurrent.withLock { $0 = false }
        activationGeneration += 1
        workspaceID = nil
        workspaceObservation?.cancel()
        workspaceObservation = nil
        isSwitchingRuntime = false
        errorMessage = nil
        runtimeTask?.cancel()
        runtimeTask = nil
    }

    package func waitForRuntimeContext() async -> Bool {
        guard let runtimeTask else { return false }
        return await runtimeTask.value
    }

    /// The tool waits for the same owner's queued UI saves, then compares the persisted value in the write transaction.
    package func setOutputLanguage(_ language: SummaryLanguage, workspaceID target: UUID, expected: SummaryLanguage) async throws -> Bool {
        guard let dbQueue else { return false }
        await saveTask?.value
        try Task.checkCancellation()
        guard workspaceID == target, generationSettings.outputLanguage == expected else { return false }
        let activation = activationGeneration
        let activationIsCurrent = activationIsCurrent
        persistenceGeneration += 1
        let persistence = persistenceGeneration
        let saved = try await MeetingRepository(dbQueue: dbQueue).updateWorkspaceOutputLanguage(
            id: target, language: language, expected: expected,
            isCurrent: { activationIsCurrent.withLock { $0 } }
        )
        let workspace: WorkspaceRecord? = if let saved {
            saved
        } else {
            try await WorkspaceReadStore(database: dbQueue).workspace(id: target)
        }
        // A later UI edit or Workspace switch owns the display. Never restore an older snapshot over it.
        if let workspace, workspaceID == target, activationGeneration == activation, persistenceGeneration == persistence {
            isApplying = true
            generationSettings.outputLanguage = workspace.generationSettings.outputLanguage
            isApplying = false
            if workspaceSelection.workspace?.id == target { workspaceSelection.workspace = workspace }
        }
        return saved != nil
    }

    private func observeWorkspace() {
        workspaceObservation?.cancel()
        guard let dbQueue, let workspaceID else { return }
        let generation = activationGeneration
        workspaceObservation = WorkspaceReadStore(database: dbQueue).observeWorkspace(id: workspaceID).start(
            onError: { _ in },
            onChange: { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Wait only for local saves, then read the latest row rather than an older observation.
                    let savedGeneration = self.persistenceGeneration
                    await self.saveTask?.value
                    guard let workspace = try? await WorkspaceReadStore(database: dbQueue).workspace(id: workspaceID),
                          self.activationGeneration == generation, self.persistenceGeneration == savedGeneration,
                          self.workspaceID == workspaceID else { return }
                    self.apply(WorkspaceAISettingsSnapshot(
                        workspace: workspace,
                        localAccountSettings: self.localAccountSettings,
                        preferences: self.setupPreferences
                    ))
                    if workspaceSelection.workspace?.id == workspaceID {
                        workspaceSelection.workspace = workspace
                    }
                }
            }
        )
    }

    private func apply(_ settings: WorkspaceAISettingsSnapshot) {
        isApplying = true
        workspaceID = settings.workspaceID
        generationSettings = settings.generationSettings
        chatModelID = settings.chatModelID
        chatReasoningEffort = settings.chatReasoningEffort
        isApplying = false
    }

    private func saveAccountSettings(_ snapshot: WorkspaceAISettingsSnapshot) {
        setupPreferences.saveLocalInferenceSettings(AccountInferenceSettings(snapshot: snapshot))
    }

    private func persistIfChanged<T: Equatable>(_ oldValue: T, _ newValue: T, persistsWorkspace: Bool = false) {
        guard oldValue != newValue, !isApplying, let snapshot else { return }
        saveAccountSettings(snapshot)
        guard persistsWorkspace, let dbQueue else { return }
        errorMessage = nil
        persistenceGeneration += 1
        let generation = activationGeneration
        let previousTask = saveTask
        saveTask = Task { [weak self] in
            await previousTask?.value
            guard !Task.isCancelled else { return }
            do {
                let workspace = try await MeetingRepository(dbQueue: dbQueue).updateWorkspaceAISettings(snapshot)
                guard let self,
                      self.activationGeneration == generation,
                      self.workspaceID == snapshot.workspaceID,
                      let workspace
                else { return }
                if workspaceSelection.workspace?.id == workspace.id {
                    workspaceSelection.workspace = workspace
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self,
                      self.activationGeneration == generation,
                      self.workspaceID == snapshot.workspaceID
                else { return }
                self.errorMessage = error.localizedDescription
                if let workspace = try? await WorkspaceReadStore(database: dbQueue).workspace(id: snapshot.workspaceID) {
                    self.apply(WorkspaceAISettingsSnapshot(
                        workspace: workspace,
                        localAccountSettings: self.localAccountSettings,
                        preferences: self.setupPreferences
                    ))
                    self.scheduleRuntimeActivation(clearingError: false)
                }
            }
        }
    }

    private func persistLocalAccountSettingsIfChanged<T: Equatable>(_ oldValue: T, _ newValue: T) {
        guard oldValue != newValue, !isApplying else { return }
        setupPreferences.localAccountAISettings = localAccountSettings
        if workspaceID == nil, SetupTourPresentationPolicy.hasSavedProgress(in: setupPreferences) {
            SetupTourPresentationPolicy.saveProviderDraft(
                provider: localProvider,
                databricksProfile: databricksProfile,
                in: setupPreferences
            )
        }
        scheduleRuntimeActivation()
    }

    private func scheduleRuntimeActivation(clearingError: Bool = true) {
        guard let snapshot else { return }
        let generation = activationGeneration
        let activateRuntime = activateRuntime
        runtimeTask?.cancel()
        if clearingError { errorMessage = nil }
        isSwitchingRuntime = true
        willActivateRuntime()
        runtimeTask = Task { [weak self] in
            do {
                try await activateRuntime(snapshot)
                guard let self,
                      self.activationGeneration == generation,
                      self.workspaceID == snapshot.workspaceID
                else { return false }
                self.isSwitchingRuntime = false
                return true
            } catch is CancellationError {
                guard !Task.isCancelled,
                      let self,
                      self.activationGeneration == generation,
                      self.workspaceID == snapshot.workspaceID
                else { return false }
                self.isSwitchingRuntime = false
                self.errorMessage = AIConfigurationError.accountNotReady.localizedDescription
                return false
            } catch {
                guard let self,
                      self.activationGeneration == generation,
                      self.workspaceID == snapshot.workspaceID
                else { return false }
                self.isSwitchingRuntime = false
                self.errorMessage = error.localizedDescription
                return false
            }
        }
    }
}
