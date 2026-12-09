import CryptoKit
import DahliaDomain
import DahliaFoundation
@preconcurrency import EventKit
import Foundation
import Observation

package enum MacCalendarAuthorizationStatus: Equatable {
    case notDetermined
    case restricted
    case denied
    case fullAccess
    case writeOnly

    package var canReadEvents: Bool {
        self == .fullAccess
    }
}

package protocol MacCalendarEventStoreProviding: Sendable {
    var initialAuthorizationStatus: MacCalendarAuthorizationStatus { get }

    func authorizationStatus() async -> MacCalendarAuthorizationStatus
    func requestFullAccessToEvents() async throws -> Bool
    func fetchCalendarList() async throws -> [CalendarListItem]
    func fetchUpcomingEvents(calendars: [CalendarListItem], now: Date, until intervalEnd: Date) async throws -> [CalendarEvent]
}

@MainActor
@Observable
package final class MacCalendarStore: CalendarEventSourceStore {
    package static let selectedCalendarIDsKey = CalendarPreferences.macSelectionKey
    package static let didInitializeSelectionKey = CalendarPreferences.macSelectionInitializedKey

    package enum State: Equatable {
        case notDetermined
        case accessDenied
        case loading
        case needsCalendarSelection
        case loaded
        case failed
    }

    package private(set) var state: State
    package private(set) var availableCalendars: [CalendarListItem] = []
    private var hasLoadedCalendarMetadata = false
    package private(set) var upcomingEvents: [CalendarEvent] = []
    package private(set) var lastErrorMessage: String?
    package private(set) var selectedCalendarIDs: Set<String>
    package private(set) var authorizationStatus: MacCalendarAuthorizationStatus

    package var isAuthorized: Bool {
        authorizationStatus.canReadEvents
    }

    package var isBusy: Bool {
        state == .loading
    }

    private let eventStoreProvider: any MacCalendarEventStoreProviding
    private let preferences: CalendarPreferences
    private let reportError: @Sendable (any Error) -> Void
    private let now: () -> Date
    private let refreshInterval: TimeInterval
    private let daysAhead: Int
    private let storeChangedNotification: Notification.Name?
    package var hasFetchedEvents: Bool { lastRefreshAt != nil && state == .loaded }

    private var isActive = true
    private var lastRefreshAt: Date?
    private var storeChangedTask: Task<Void, Never>?
    private var readRevision: UInt64 = 0
    private var refreshGeneration: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var refreshTaskID: UUID?

    package init(
        eventStoreProvider: any MacCalendarEventStoreProviding = EventKitMacCalendarEventStore(),
        preferences: PreferencesStore,
        now: @escaping () -> Date = Date.init,
        refreshInterval: TimeInterval = 300,
        daysAhead: Int = 7,
        storeChangedNotification: Notification.Name? = .EKEventStoreChanged,
        reportError: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        self.eventStoreProvider = eventStoreProvider
        self.preferences = CalendarPreferences(store: preferences)
        self.reportError = reportError
        self.now = now
        self.refreshInterval = refreshInterval
        self.daysAhead = daysAhead
        self.storeChangedNotification = storeChangedNotification
        self.selectedCalendarIDs = self.preferences.macSelectedCalendarIDs
        self.authorizationStatus = eventStoreProvider.initialAuthorizationStatus
        self.state = Self.state(for: eventStoreProvider.initialAuthorizationStatus)

        if let storeChangedNotification {
            storeChangedTask = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: storeChangedNotification) {
                    await self?.handleEventStoreChanged()
                }
            }
        }
    }

    isolated deinit {
        storeChangedTask?.cancel()
    }

    package func stop() {
        isActive = false
        invalidateCurrentRefresh()
        clearRuntimeState()
        storeChangedTask?.cancel()
        storeChangedTask = nil
    }

    package func requestAccess() async {
        beginLoading()
        do {
            let granted = try await eventStoreProvider.requestFullAccessToEvents()
            authorizationStatus = await eventStoreProvider.authorizationStatus()
            guard granted else {
                clearRuntimeState()
                state = .accessDenied
                return
            }
            await refreshIfNeeded(force: true)
        } catch {
            handle(error)
            recomputeStateIfNeeded()
        }
    }

    package func refreshIfNeeded(force: Bool = false) async {
        guard isActive else { return }
        if !force, let refreshTask, !refreshTask.isCancelled {
            if lastRefreshAt == nil {
                await refreshTask.value
            }
            return
        }

        if force {
            refreshTask?.cancel()
        }
        let taskID = UUID.v7()
        let task = Task { [weak self] in
            guard let self else { return }
            await performRefresh(force: force)
        }
        refreshTaskID = taskID
        refreshTask = task
        await task.value
        guard refreshTaskID == taskID else { return }
        refreshTask = nil
        refreshTaskID = nil
    }

    /// Reads the selected calendars for any range now, without changing the refreshed projection.
    package func events(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        guard isActive, isAuthorized else { throw CancellationError() }
        let revision = readRevision
        let calendars = availableCalendars.filter { selectedCalendarIDs.contains($0.id) }
        guard hasLoadedCalendarMetadata, Set(calendars.map(\.id)) == selectedCalendarIDs else {
            throw CalendarAccessError(message: "The selected calendar list has not loaded. Try again once it finishes.")
        }
        guard !calendars.isEmpty else { return [] }
        let events = try await eventStoreProvider.fetchUpcomingEvents(calendars: calendars, now: start, until: end)
        try Task.checkCancellation()
        guard revision == readRevision else { throw CancellationError() }
        return events
    }

    private func performRefresh(force: Bool) async {
        guard await prepareRefresh(force: force) else { return }

        refreshGeneration &+= 1
        let generation = refreshGeneration
        beginLoadingIfNeeded()
        do {
            let calendars = try await eventStoreProvider.fetchCalendarList()
            try Task.checkCancellation()
            guard isCurrentRefresh(generation) else { return }
            if availableCalendars != calendars { availableCalendars = calendars }
            initializeSelectionIfNeeded()
            pruneSelectedCalendars()
            hasLoadedCalendarMetadata = true

            guard !selectedCalendarIDs.isEmpty else {
                applyRefreshedEvents([])
                return
            }

            let selectedCalendars = availableCalendars.filter { selectedCalendarIDs.contains($0.id) }
            let refreshStart = now()
            let events = try await eventStoreProvider.fetchUpcomingEvents(
                calendars: selectedCalendars,
                now: refreshStart,
                until: Calendar.current.date(byAdding: .day, value: daysAhead, to: refreshStart) ?? refreshStart
            )
            try Task.checkCancellation()
            guard isCurrentRefresh(generation) else { return }
            applyRefreshedEvents(events)
        } catch is CancellationError {
            guard isCurrentRefresh(generation) else { return }
            if lastRefreshAt != nil {
                recomputeState()
            }
        } catch {
            guard isCurrentRefresh(generation) else { return }
            handle(error)
            recomputeStateIfNeeded()
        }
    }

    private func prepareRefresh(force: Bool) async -> Bool {
        let refreshedAuthorizationStatus = await eventStoreProvider.authorizationStatus()
        guard !Task.isCancelled else { return false }
        if authorizationStatus != refreshedAuthorizationStatus {
            authorizationStatus = refreshedAuthorizationStatus
        }
        guard authorizationStatus.canReadEvents else {
            invalidateCurrentRefresh()
            clearRuntimeState()
            state = Self.state(for: authorizationStatus)
            return false
        }

        if !force,
           let lastRefreshAt,
           now().timeIntervalSince(lastRefreshAt) < refreshInterval {
            recomputeStateIfNeeded()
            return false
        }
        return true
    }

    @discardableResult
    package func toggleCalendarSelection(id: String) -> Task<Void, Never>? {
        guard isAuthorized else { return nil }
        var nextSelection = selectedCalendarIDs
        nextSelection.toggle(id)

        invalidateCurrentRefresh()
        updateSelectedCalendarIDs(nextSelection)
        return Task {
            await refreshIfNeeded(force: true)
        }
    }

    @discardableResult
    package func setCalendarSelection(_ ids: Set<String>) -> Task<Void, Never>? {
        guard isAuthorized else { return nil }
        invalidateCurrentRefresh()
        lastRefreshAt = nil
        updateSelectedCalendarIDs(ids)
        return Task {
            await refreshIfNeeded(force: true)
        }
    }

    private func beginLoading() {
        if lastErrorMessage != nil { lastErrorMessage = nil }
        if state != .loading { state = .loading }
    }

    private func beginLoadingIfNeeded() {
        guard lastRefreshAt == nil || state == .failed else { return }
        beginLoading()
    }

    private func handle(_ error: Error) {
        lastErrorMessage = error.localizedDescription
        state = .failed
        reportError(error)
    }

    private func recomputeState() {
        let newState: State = if !authorizationStatus.canReadEvents {
            Self.state(for: authorizationStatus)
        } else if !availableCalendars.isEmpty, selectedCalendarIDs.isEmpty {
            .needsCalendarSelection
        } else {
            .loaded
        }
        if state != newState {
            state = newState
        }
    }

    private func recomputeStateIfNeeded() {
        guard state != .loading else { return }
        if state != .failed {
            recomputeState()
        }
    }

    private func clearRuntimeState() {
        readRevision &+= 1
        hasLoadedCalendarMetadata = false
        if !availableCalendars.isEmpty { availableCalendars = [] }
        if !upcomingEvents.isEmpty { upcomingEvents = [] }
        lastRefreshAt = nil
    }

    private func initializeSelectionIfNeeded() {
        guard !preferences.macSelectionInitialized else { return }
        updateSelectedCalendarIDs(Set(availableCalendars.map(\.id)))
        preferences.macSelectionInitialized = true
    }

    private func updateSelectedCalendarIDs(_ ids: Set<String>, pruneUnavailable: Bool = false) {
        let availableIDs = Set(availableCalendars.map(\.id))
        let filtered = if pruneUnavailable {
            ids.intersection(availableIDs)
        } else {
            availableIDs.isEmpty ? ids : ids.intersection(availableIDs)
        }
        guard selectedCalendarIDs != filtered else { return }
        readRevision &+= 1
        selectedCalendarIDs = filtered
        preferences.macSelectedCalendarIDs = filtered
    }

    private func pruneSelectedCalendars() {
        updateSelectedCalendarIDs(selectedCalendarIDs, pruneUnavailable: true)
    }

    private func handleEventStoreChanged() async {
        lastRefreshAt = nil
        await refreshIfNeeded(force: true)
    }

    private func invalidateCurrentRefresh() {
        refreshGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        refreshTaskID = nil
    }

    private func isCurrentRefresh(_ generation: UInt64) -> Bool {
        generation == refreshGeneration
    }

    private static func state(for authorizationStatus: MacCalendarAuthorizationStatus) -> State {
        switch authorizationStatus {
        case .notDetermined:
            .notDetermined
        case .restricted, .denied, .writeOnly:
            .accessDenied
        case .fullAccess:
            .loaded
        }
    }

    private func applyRefreshedEvents(_ events: [CalendarEvent]) {
        if upcomingEvents != events { upcomingEvents = events }
        lastRefreshAt = now()
        if lastErrorMessage != nil { lastErrorMessage = nil }
        recomputeState()
    }

}
