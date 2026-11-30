import Foundation
import Observation

/// The OTel collector's destination, chosen in Settings. It is requested again whenever the account it names, or that
/// account's catalog and schema, changes, so the collector never keeps sending for a configuration that is gone.
@MainActor
@Observable
final class OTelSettingsModel {
    static let shared = OTelSettingsModel()

    struct Option: Identifiable, Equatable {
        let account: ProviderAccount
        let name: String
        var id: UUID { account.connectionID }
    }

    /// The configuration last submitted to the collector, which owns preparation independently of its caller.
    private struct Requested: Equatable {
        let account: ProviderAccount?
        let location: DatabricksCatalogSchema?
    }

    private(set) var options: [Option] = []
    private(set) var selection: ProviderAccount?
    private(set) var status = OTelCollector.Status()
    /// What Pi's traces carry besides metadata. Processes launch with it; one with more than this sends nothing more.
    private(set) var content: Set<OTelContent>
    private let defaults: UserDefaults
    private let collector: OTelCollector
    private let loadOptions: @MainActor () async -> [Option]
    private let loadLocation: @MainActor (UUID) async -> DatabricksCatalogSchema?
    private var refreshGeneration = 0
    private var requested: Requested?
    private var refreshTask: Task<Void, Never>?
    private var observers: [Task<Void, Never>] = []
    private var locationObserver: (id: UUID, task: Task<Void, Never>)?

    init(
        defaults: UserDefaults = .standard,
        collector: OTelCollector = .shared,
        loadOptions: @escaping @MainActor () async -> [Option] = {
            let databricks = await (try? DatabricksOAuthService.shared.connections()) ?? []
            return DahliaCloudAccountController.shared.connections.filter(\.isSignedIn).map {
                Option(account: .dahlia(connectionID: $0.id), name: $0.displayName)
            } + databricks.map { Option(account: .databricks(connectionID: $0.id), name: $0.displayName) }
        },
        loadLocation: @escaping @MainActor (UUID) async -> DatabricksCatalogSchema? = {
            try? await DatabricksCatalogSchema.load(connectionID: $0)
        }
    ) {
        self.defaults = defaults
        self.content = OTelContent.current(defaults: defaults)
        self.collector = collector
        self.loadOptions = loadOptions
        self.loadLocation = loadLocation
    }

    func start() {
        guard observers.isEmpty else { return }
        observers.append(Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .databricksConnectionDidChange) {
                self?.requestRefresh(reprepare: true)
            }
        })
        requestRefresh()
    }

    /// Notifications schedule refreshes without waiting for remote destination preparation.
    @discardableResult
    func requestRefresh(reprepare: Bool = false) -> Task<Void, Never> {
        refreshGeneration += 1
        let generation = refreshGeneration
        if reprepare { requested = nil }
        refreshTask?.cancel()
        let task = Task { await refresh(generation: generation) }
        refreshTask = task
        return task
    }

    func select(_ account: ProviderAccount?) async {
        OTelDestinationSetting.save(account, defaults: defaults)
        await requestRefresh().value
    }

    func setContent(_ item: OTelContent, isOn: Bool) {
        collector.setContent(item, isOn: isOn)
        if isOn { content.insert(item) } else { content.remove(item) }
        OTelContent.save(content, defaults: defaults)
    }

    /// Prepares the destination again, such as after the user fixed a permission.
    func retry() async {
        await requestRefresh(reprepare: true).value
    }

    /// Reads the setting and the accounts again, and hands the collector a changed destination.
    private func refresh(generation: Int) async {
        let loaded = await loadOptions()
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        options = loaded
        let account = OTelDestinationSetting.current(defaults: defaults, accounts: options.map(\.account))
        selection = account
        observeLocation(of: account)
        var location: DatabricksCatalogSchema?
        if let id = account?.databricksConnectionID { location = await loadLocation(id) }
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        let next = Requested(account: account, location: location)
        guard next != requested else { return }
        requested = next
        await collector.apply(account)
        let currentStatus = await collector.status
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        status = currentStatus
    }

    /// Keeps `status` current while Settings shows it.
    func watchStatus() async {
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
            (id, Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: DatabricksCatalogSchema.didChange(connectionID: id)) {
                    self?.requestRefresh()
                }
            })
        }
    }
}
