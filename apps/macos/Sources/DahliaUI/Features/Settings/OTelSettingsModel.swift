import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

/// The OTel collector's destination, chosen in Settings. It is requested again whenever the account it names, or that
/// account's catalog and schema, changes, so the collector never keeps sending for a configuration that is gone.
@MainActor
@Observable
package final class OTelSettingsModel {
    package struct Option: Identifiable, Equatable {
        package let account: ProviderAccount
        package let name: String
        package var id: UUID { account.connectionID }

        package init(account: ProviderAccount, name: String) {
            self.account = account
            self.name = name
        }
    }

    /// The configuration last submitted to the collector, which owns preparation independently of its caller.
    private struct Requested: Equatable {
        package let account: ProviderAccount?
        package let location: DatabricksCatalogSchema?

        package init(account: ProviderAccount? = nil, location: DatabricksCatalogSchema? = nil) {
            self.account = account
            self.location = location
        }
    }

    package private(set) var options: [Option] = []
    package private(set) var selection: ProviderAccount?
    package private(set) var status = OTelStatus()
    /// What Pi's traces carry besides metadata. Processes launch with it; one with more than this sends nothing more.
    package private(set) var content: Set<OTelContent>
    private let connectionChanges: MainActorEventSource<Void>
    private let settingsChanges: MainActorEventSource<ProviderAccountSettingsChanged>
    private let preferences: PreferencesAccess
    private let collector: any OTelCollecting
    private let prepareDestination: (@Sendable (ProviderAccount) async throws -> OTLPDestination?)?
    private let loadOptions: @MainActor () async -> [Option]
    private let loadLocation: @MainActor (UUID) async -> DatabricksCatalogSchema?
    private var refreshGeneration = 0
    private var requested: Requested?
    private var refreshTask: Task<Void, Never>?
    private var observers: [Task<Void, Never>] = []
    private var locationObserver: (id: UUID, task: Task<Void, Never>)?

    package init(
        defaults: UserDefaults? = nil,
        collector: any OTelCollecting,
        oauth: DatabricksOAuthService? = nil,
        providerAccounts: ProviderAccountDatabase = ProviderAccountDatabase(),
        loadOptions: (@MainActor () async -> [Option])? = nil,
        loadLocation: (@MainActor (UUID) async -> DatabricksCatalogSchema?)? = nil
    ) {
        let defaults = defaults ?? PreferencesStore().defaults
        let preferences = PreferencesAccess(defaults: defaults)
        self.connectionChanges = (oauth?.directory ?? providerAccounts.directory).databricksChanges
        self.settingsChanges = providerAccounts.directory.settingsChanges
        self.preferences = preferences
        self.content = preferences.tracingContent
        self.collector = collector
        if let oauth {
            self.prepareDestination = { account in try await account.otlpDestination(repository: providerAccounts.settingsStore(), oauth: oauth) }
        } else {
            self.prepareDestination = nil
        }
        let oauth = oauth ?? .browser()
        self.loadOptions = loadOptions ?? {
            await ((try? oauth.connections()) ?? []).map {
                Option(account: .databricks(connectionID: $0.id), name: $0.displayName)
            }
        }
        self.loadLocation = loadLocation ?? {
            try? await DatabricksCatalogSchema.load(connectionID: $0, repository: providerAccounts.settingsStore())
        }
    }

    package func start() {
        guard observers.isEmpty else { return }
        let events = connectionChanges.events()
        observers.append(Task { [weak self] in
            for await _ in events {
                self?.requestRefresh(reprepare: true)
            }
        })
        requestRefresh()
    }

    package func stop() async {
        refreshGeneration += 1
        let tasks = observers + [refreshTask, locationObserver?.task].compactMap(\.self)
        observers = []
        refreshTask = nil
        locationObserver = nil
        for task in tasks {
            task.cancel()
        }
        for task in tasks {
            await task.value
        }
    }

    /// Notifications schedule refreshes without waiting for remote destination preparation.
    @discardableResult
    package func requestRefresh(reprepare: Bool = false) -> Task<Void, Never> {
        refreshGeneration += 1
        let generation = refreshGeneration
        if reprepare { requested = nil }
        refreshTask?.cancel()
        let task = Task { await refresh(generation: generation) }
        refreshTask = task
        return task
    }

    package func select(_ account: ProviderAccount?) async {
        preferences.setTracingDestination(account)
        await requestRefresh().value
    }

    package func setContent(_ item: OTelContent, isOn: Bool) {
        collector.setContent(item, isOn: isOn)
        if isOn { content.insert(item) } else { content.remove(item) }
        preferences.tracingContent = content
    }

    /// Prepares the destination again, such as after the user fixed a permission.
    package func retry() async {
        await requestRefresh(reprepare: true).value
    }

    /// Reads the setting and the accounts again, and hands the collector a changed destination.
    private func refresh(generation: Int) async {
        let loaded = await loadOptions()
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        options = loaded
        let account = preferences.tracingDestination(accounts: options.map(\.account))
        selection = account
        observeLocation(of: account)
        var location: DatabricksCatalogSchema?
        if let id = account?.databricksConnectionID { location = await loadLocation(id) }
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        let next = Requested(account: account, location: location)
        guard next != requested else { return }
        requested = next
        await collector.apply(account, prepare: prepareDestination)
        let currentStatus = await collector.status
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        status = currentStatus
    }

    /// Keeps `status` current while Settings shows it.
    package func watchStatus() async {
        while !Task.isCancelled {
            status = await collector.status
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func observeLocation(of account: ProviderAccount?) {
        let id = account?.databricksConnectionID
        guard id != locationObserver?.id else { return }
        locationObserver?.task.cancel()
        locationObserver = id.map { id in
            let events = settingsChanges.events()
            return (id, Task { [weak self] in
                for await change in events where change.accountID == id {
                    self?.requestRefresh()
                }
            })
        }
    }
}
