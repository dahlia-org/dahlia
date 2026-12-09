import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

/// A service adapter owns one connection's authentication and replaceable event projection.
/// Other services (including Microsoft 365) can implement this without sharing Google's session or selection.
@MainActor
package protocol CalendarConnectionStore: CalendarEventSourceStore {
    var state: CalendarConnectionState { get }
    var lastErrorMessage: String? { get }
    var hasFetchedEvents: Bool { get }
    var readRevision: UInt64 { get }
    func setActive(_ active: Bool)
    /// Reads the selected calendars for any range now, without changing the projection.
    func events(from start: Date, to end: Date) async throws -> [CalendarEvent]
}

@MainActor
@Observable
package final class CalendarProviderCollection: CalendarEventSourceStore {
    package static let enabledConnectionsKey = CalendarPreferences.enabledConnectionsKey

    package let source: CalendarSource = .google
    package private(set) var connections: [CalendarProviderConnection] = []
    package private(set) var enabledIDs: Set<String>
    package private(set) var catalogError: String?
    package private(set) var stores: [String: any CalendarConnectionStore] = [:]
    @ObservationIgnored private var routeObserver: MainActorNotificationObservation<GoogleCalendarRouteChanged>?
    @ObservationIgnored private var accountObserver: MainActorNotificationObservation<DatabricksConnectionsChanged>?
    private var catalogRevision = 0
    private var readGeneration = 0
    private var didLoadCatalog = false
    private var isActive = false
    private let preferences: CalendarPreferences
    private let loadConnections: @MainActor () async throws -> [CalendarProviderConnection]
    private let makeStore: @MainActor (CalendarProviderConnection) -> (any CalendarConnectionStore)?

    package init(
        preferences: PreferencesStore,
        observesChanges: Bool = true,
        notificationCenter: NotificationCenter = .default,
        loadConnections: @escaping @MainActor () async throws -> [CalendarProviderConnection],
        makeStore: @escaping @MainActor (CalendarProviderConnection) -> (any CalendarConnectionStore)?
    ) {
        self.preferences = CalendarPreferences(store: preferences)
        self.loadConnections = loadConnections
        self.makeStore = makeStore
        enabledIDs = self.preferences.enabledConnectionIDs ?? []
        if observesChanges {
            routeObserver = MainActorNotificationObservation(message: GoogleCalendarRouteChanged.self, center: notificationCenter) { [weak self] _ in
                Task { await self?.reloadConnections() }
            }
            accountObserver = MainActorNotificationObservation(
                message: DatabricksConnectionsChanged.self,
                center: notificationCenter
            ) { [weak self] _ in
                Task { await self?.reloadConnections() }
            }
        }
    }

    package func activateAfterAccountMigration() async {
        enabledIDs = preferences.migratedEnabledConnectionIDs
        isActive = true
        await reloadConnections()
    }

    /// Stops refresh and invalidates pending catalog reads without changing saved enablement.
    package func stop() {
        isActive = false
        catalogRevision += 1
        readGeneration += 1
        for store in stores.values {
            store.setActive(false)
        }
    }

    package func reloadConnections() async {
        guard isActive else { return }
        catalogRevision += 1
        readGeneration += 1
        let revision = catalogRevision
        do {
            let catalog = try await loadConnections()
            guard revision == catalogRevision else { return }
            didLoadCatalog = true
            catalogError = nil
            let ids = Set(catalog.map(\.id))
            for id in Set(stores.keys).subtracting(ids) {
                stores.removeValue(forKey: id)?.setActive(false)
            }
            enabledIDs.formIntersection(ids)
            preferences.setEnabledConnectionIDs(enabledIDs)
            for connection in catalog {
                let id = connection.id
                guard let store = stores[id] ?? makeStore(connection) else { continue }
                store.setActive(enabledIDs.contains(id))
                stores[id] = store

            }
            connections = catalog
        } catch {
            guard revision == catalogRevision else { return }
            catalogError = error.localizedDescription
        }
    }

    package func setEnabled(_ enabled: Bool, for id: String) {
        guard isActive, let store = stores[id] else { return }
        readGeneration += 1
        if enabled { enabledIDs.insert(id) } else { enabledIDs.remove(id) }
        preferences.setEnabledConnectionIDs(enabledIDs)
        store.setActive(enabled)
        if enabled { Task { await store.refreshIfNeeded(force: false) } }
    }

    package func refreshIfNeeded(force: Bool) async {
        guard isActive else { return }
        if !didLoadCatalog { await reloadConnections() }
        await withTaskGroup(of: Void.self) { group in
            for id in enabledIDs.sorted() {
                guard let store = stores[id] else { continue }
                group.addTask { await store.refreshIfNeeded(force: force) }
            }
        }
    }

    package var enabledConnections: [CalendarProviderConnection] { connections.filter { enabledIDs.contains($0.id) } }
    package var isLoaded: Bool { state == .loaded }
    package var hasLoadedConnection: Bool { enabledIDs.contains { stores[$0]?.state == .loaded } }
    package var successfullyLoadedProviderIDs: Set<String> {
        guard isActive, catalogError == nil else { return [] }
        return Set(enabledIDs.filter { stores[$0]?.state == .loaded && stores[$0]?.hasFetchedEvents == true })
    }

    package struct ReadRevision: Equatable {
        var generation: Int
        var stores: [String: UInt64]
    }

    package var readRevision: ReadRevision {
        ReadRevision(generation: readGeneration, stores: Dictionary(uniqueKeysWithValues: enabledIDs.compactMap { id in
            stores[id].map { (id, $0.readRevision) }
        }))
    }

    /// Reads each enabled connection now, independently of the display cache's last refresh.
    package func events(from start: Date, to end: Date) async -> (events: [CalendarEvent], providers: Set<String>) {
        guard isActive else { return ([], []) }
        let revision = readRevision
        var result: (events: [CalendarEvent], providers: Set<String>) = ([], [])
        for id in enabledIDs.sorted() {
            guard !Task.isCancelled, revision == readRevision else { return ([], []) }
            guard let events = try? await stores[id]?.events(from: start, to: end) else { continue }
            result.events += events.map { $0.scoped(to: id) }
            result.providers.insert(id)
        }
        guard !Task.isCancelled, revision == readRevision else { return ([], []) }
        return result
    }

    package var loadedEvents: [CalendarEvent] {
        guard isActive else { return [] }
        return enabledIDs.sorted().filter { stores[$0]?.state == .loaded }.flatMap { id in
            (stores[id]?.upcomingEvents ?? []).map { $0.scoped(to: id) }
        }
    }

    package var lastErrorMessage: String? { enabledIDs.sorted().compactMap { stores[$0]?.lastErrorMessage }.first ?? catalogError }

    package var upcomingEvents: [CalendarEvent] {
        guard isActive else { return [] }
        return enabledIDs.sorted().flatMap { id in
            (stores[id]?.upcomingEvents ?? []).map { $0.scoped(to: id) }
        }.deduplicatedAcrossSources()
    }

    package var state: CalendarConnectionState {
        guard isActive, didLoadCatalog else { return .signedOut }
        let enabledStates = enabledIDs.sorted().map { stores[$0]?.state ?? .unconfigured }
        // Healthy providers keep publishing while another connection loads or needs attention.
        return enabledStates.first(where: \.requiresUserAttention)
            ?? (enabledStates.contains(.loading) ? .loading : enabledStates.isEmpty ? .signedOut : .loaded)
    }
}
