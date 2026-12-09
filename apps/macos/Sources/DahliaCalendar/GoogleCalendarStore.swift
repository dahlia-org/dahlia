import AppKit
import CryptoKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

@MainActor
@Observable
package final class GoogleCalendarStore: CalendarConnectionStore {
    /// The selection saved before it became per account; read only as each account's default.
    package static let selectedCalendarIDsKey = CalendarPreferences.googleSelectionKey

    /// Each account reaches Google by its own route, possibly as another Google account, so each keeps its selection.
    package static var accountSelectedCalendarIDsKey: String {
        CalendarPreferences.accountGoogleSelectionKey
    }

    package typealias State = CalendarConnectionState

    package internal(set) var state: State
    package internal(set) var account: GoogleCalendarAccount?
    package internal(set) var availableCalendars: [CalendarListItem] = []
    var hasLoadedCalendarMetadata = false
    package internal(set) var upcomingEvents: [CalendarEvent] = []
    package private(set) var lastErrorMessage: String?
    package internal(set) var selectedCalendarIDs: Set<String>

    package var isAuthorized: Bool {
        currentSession?.hasScopes(GoogleOAuthScope.calendar) == true
    }

    package var isConfigured: Bool {
        signInProvider.isConfigured
    }

    package var isBusy: Bool {
        state == .loading
    }

    package var usesDatabricksProxy: Bool {
        (signInProvider as? DatabricksProxyGoogleSignInProvider)?.isProxyActive == true
    }

    package var databricksConnectionPageURL: URL? {
        (signInProvider as? DatabricksProxyGoogleSignInProvider)?.connectionPageURL
    }

    /// Disconnect stays available while this is true, even when the proxy route is failing or not yet granted.
    package var restoresThroughDatabricksProxy: Bool {
        (signInProvider as? DatabricksProxyGoogleSignInProvider)?.restoresThroughProxy == true
    }

    let signInProvider: any GoogleSignInProviding
    let configuredProvider: GoogleCalendarProvider?
    var currentProvider: GoogleCalendarProvider { configuredProvider ?? preferences.currentGoogleProvider }
    var isActive: Bool
    let apiClient: any GoogleCalendarAPIClientProviding
    let preferences: CalendarPreferences
    private let reportError: @Sendable (any Error) -> Void
    /// The account whose selection is loaded; a load still running for the previous account saves to it, not the new one.
    let now: () -> Date
    let refreshInterval: TimeInterval
    private let daysAhead: Int
    let presentingWindowProvider: @MainActor () -> NSWindow?
    var currentSession: GoogleSession?
    package internal(set) var readRevision: UInt64 = 0
    package var hasFetchedEvents: Bool { lastRefreshAt != nil && state == .loaded }

    var lastRefreshAt: Date?
    var didAttemptRestore = false
    var isDisconnecting = false
    var isLoadingAccountData = false
    private var authChangeObserver: GoogleAuthSessionObserver?
    @ObservationIgnored private var registeredSignOutObserver: MainActorNotificationObservation<GoogleProviderAccountSessionChange>?
    private var directSignOutObserver: GoogleAuthSessionObserver?
    @ObservationIgnored private var providerChangeObserver: MainActorNotificationObservation<Bool>?
    var provider: GoogleCalendarProvider?
    var refreshGeneration: UInt64 = 0
    private var refreshTask: Task<Void, Never>?
    private var refreshTaskID: UUID?
    /// Holds the last fetched events per account, shown while a launch or account switch restores the session.
    /// One small file replaced whole: the events are a disposable snapshot, so they stay out of SQLite and UserDefaults.
    let eventsCache: CalendarEventsCache
    let eventsCacheDirectory: URL?
    let cachedEventsLoader: @Sendable (URL) async -> [CalendarEvent]
    var cachedEventsSnapshot: [CalendarEvent]?
    var eventsCacheWriteTask: Task<Void, Never>?

    package init(
        directory: ProviderAccountDirectory = ProviderAccountDirectory(),
        signInProvider: any GoogleSignInProviding,
        provider: GoogleCalendarProvider? = nil,
        initiallyActive: Bool = true,
        apiClient: any GoogleCalendarAPIClientProviding = GoogleCalendarAPIClient(),
        preferences: PreferencesStore,
        now: @escaping () -> Date = Date.init,
        refreshInterval: TimeInterval = 300,
        daysAhead: Int = 7,
        presentingWindowProvider: @escaping @MainActor () -> NSWindow? = { NSApp.keyWindow ?? NSApp.mainWindow },
        eventsCacheDirectory: URL? = nil,
        providerChangeNotification: Notification.Name = GoogleCalendarProvider.didChange,
        directSessionChangeNotification: Notification.Name = .googleSessionDidChange,
        registeredSessionChangeNotification: Notification.Name = GoogleProviderAccount.sessionDidChange,
        cachedEventsLoader: (@Sendable (URL) async -> [CalendarEvent])? = nil,
        reportError: @escaping @Sendable (any Error) -> Void = { _ in }
    ) {
        self.eventsCacheDirectory = eventsCacheDirectory
        let eventsCache = CalendarEventsCache()
        self.eventsCache = eventsCache
        self.cachedEventsLoader = cachedEventsLoader ?? { await eventsCache.read(at: $0) }
        self.signInProvider = signInProvider
        self.configuredProvider = provider
        self.isActive = initiallyActive
        self.apiClient = apiClient
        self.preferences = CalendarPreferences(store: preferences, directory: directory)
        self.reportError = reportError
        self.now = now
        self.refreshInterval = refreshInterval
        self.daysAhead = daysAhead
        self.presentingWindowProvider = presentingWindowProvider
        let sessionDidChangeNotification = signInProvider.sessionDidChangeNotification
        self.selectedCalendarIDs = self.preferences.googleSelectedCalendarIDs(
            provider: provider ?? self.preferences.currentGoogleProvider, scoped: provider != nil
        )
        self.state = signInProvider.isConfigured ? .signedOut : .unconfigured
        authChangeObserver = GoogleAuthSessionObserver(notificationName: sessionDidChangeNotification) { [weak self] forceSignOut in
            await self?.handleAuthSessionChanged(forceSignOut: forceSignOut)
        }
        // Direct identity management is independent of the selected Calendar route.
        directSignOutObserver = GoogleAuthSessionObserver(notificationName: directSessionChangeNotification) { [weak self] disconnected in
            guard let self, disconnected else { return }
            if self.provider == .unassigned {
                clearRuntimeState(clearSelection: true)
                didAttemptRestore = false
                recomputeState()
            } else {
                removeEventsCache(for: .unassigned)
            }
        }
        registeredSignOutObserver = MainActorNotificationObservation(
            name: registeredSessionChangeNotification,
            decode: GoogleProviderAccountSessionChange.makeMessage
        ) { [weak self] change in
            guard let self, change.disconnected else { return }
            let source = GoogleCalendarProvider.google(accountID: change.accountID)
            if let configuredProvider = self.configuredProvider, configuredProvider != source { return }
            self.reloadIfProviderChanged()
            self.preferences.removeGoogleSelection(accountID: change.accountID)
            if self.provider == source {
                self.clearRuntimeState(clearSelection: true)
                self.didAttemptRestore = false
                self.recomputeState()
            } else { self.removeEventsCache(for: source) }
        }
        self.provider = currentProvider
        providerChangeObserver = MainActorNotificationObservation(
            name: providerChangeNotification, decode: { _ in true }
        ) { [weak self] _ in self?.reloadIfProviderChanged() }
    }

    package func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        clearRuntimeState(clearSelection: false)
        didAttemptRestore = false
        recomputeState()
    }

    package func refreshIfNeeded(force: Bool = false) async {
        guard isActive else { return }
        if isLoadingAccountData {
            if let refreshTask {
                await refreshTask.value
            }
            return
        }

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

    /// Reads the selected calendars for any range now, without changing the refreshed projection or its cache.
    package func toggleCalendarSelection(id: String) {
        guard isAuthorized else { return }
        var nextSelection = selectedCalendarIDs
        nextSelection.toggle(id)

        invalidateCurrentRefresh()
        updateSelectedCalendarIDs(nextSelection)
        Task {
            await refreshIfNeeded(force: true)
        }
    }

    package func setCalendarSelection(_ ids: Set<String>) {
        guard isAuthorized else { return }
        invalidateCurrentRefresh()
        lastRefreshAt = nil
        updateSelectedCalendarIDs(ids)
        Task {
            await refreshIfNeeded(force: true)
        }
    }

    /// Every attempt reads metadata before events; authentication alone never means a list was loaded.
    func loadAccountData(session: GoogleSession, generation: UInt64) async throws {
        guard isCurrentRefresh(generation) else { return }
        applySession(session)
        if lastErrorMessage != nil { lastErrorMessage = nil }

        guard session.hasScopes(GoogleOAuthScope.calendar) else {
            readRevision &+= 1
            hasLoadedCalendarMetadata = false
            if !availableCalendars.isEmpty { availableCalendars = [] }
            if !upcomingEvents.isEmpty { upcomingEvents = [] }
            lastRefreshAt = nil
            recomputeState()
            return
        }

        let calendars = try await apiClient.fetchCalendarList(session: session)
        guard isCurrentRefresh(generation) else { return }
        if availableCalendars != calendars { availableCalendars = calendars }
        pruneSelectedCalendars()
        hasLoadedCalendarMetadata = true
        isLoadingAccountData = false
        await refreshEvents(session: session, generation: generation)
    }

    private func refreshEvents(session: GoogleSession, generation: UInt64) async {
        guard !selectedCalendarIDs.isEmpty else {
            if !upcomingEvents.isEmpty { upcomingEvents = [] }
            lastRefreshAt = now()
            recomputeState()
            return
        }

        do {
            let selectedCalendars = availableCalendars.filter { selectedCalendarIDs.contains($0.id) }
            let refreshStart = now()
            let events = try await apiClient.fetchUpcomingEvents(
                session: session,
                calendars: selectedCalendars,
                now: refreshStart,
                until: Calendar.current.date(byAdding: .day, value: daysAhead, to: refreshStart) ?? refreshStart
            )
            guard isCurrentRefresh(generation) else { return }
            if upcomingEvents != events { upcomingEvents = events }
            writeEventsCache(events)
            lastRefreshAt = now()
            if lastErrorMessage != nil { lastErrorMessage = nil }
            recomputeState()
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

    /// A route can retain its ID while its Google grant changes.
    func applySession(_ session: GoogleSession) {
        let canReuseProjection = session.isAccountIdentityVerified && currentSession?.isAccountIdentityVerified == true
            && currentSession?.account.id == session.account.id
        let identityChanged = !canReuseProjection
        if identityChanged {
            readRevision &+= 1
            hasLoadedCalendarMetadata = false
            beginLoading()
            availableCalendars = []
            upcomingEvents = []
            cachedEventsSnapshot = nil
            lastRefreshAt = nil
        }
        currentSession = session
        if account != session.account { account = session.account }
    }

    func beginLoading() {
        if lastErrorMessage != nil { lastErrorMessage = nil }
        if state != .loading { state = .loading }
    }

    func beginLoadingIfNeeded() {
        guard lastRefreshAt == nil || state == .failed else { return }
        beginLoading()
    }

    func beginAccountDataLoad(cancelRefreshTask: Bool = true) -> UInt64 {
        invalidateCurrentRefresh(cancelTask: cancelRefreshTask)
        isLoadingAccountData = true
        beginLoading()
        return refreshGeneration
    }

    func handle(_ error: Error) {
        if case GoogleCalendarAPIError.proxyGoogleAuthenticationRequired = error {
            clearRuntimeState(clearSelection: false)
        }
        // A Google credential revoked on the Databricks connection page surfaces on whichever proxy request runs next;
        // it ends the session rather than failing it, so Connect starts the Databricks sign-in again.
        if let error = error as? GoogleCalendarAPIError, DatabricksProxyGoogleSignInProvider.isNotAuthorized(error) {
            clearRuntimeState(clearSelection: false)
            if lastErrorMessage != nil { lastErrorMessage = nil }
            state = .signedOut
            return
        }
        lastErrorMessage = GoogleAuthErrorFormatter.message(for: error, defaultMessage: L10n.googleCalendarUnexpectedResponse)
        state = .failed
        reportError(error)
    }

    func recomputeState() {
        let newState: State = if !isConfigured {
            .unconfigured
        } else if currentSession == nil || !isAuthorized {
            .signedOut
        } else if !availableCalendars.isEmpty, selectedCalendarIDs.isEmpty {
            .needsCalendarSelection
        } else {
            .loaded
        }
        if state != newState {
            state = newState
        }
    }

    func recomputeStateIfNeeded() {
        guard state != .loading else { return }
        if state != .failed {
            recomputeState()
        }
    }

    func transitionToUnconfiguredState() {
        clearRuntimeState(clearSelection: true)
        state = .unconfigured
    }

    func clearRuntimeState(clearSelection: Bool) {
        readRevision &+= 1
        hasLoadedCalendarMetadata = false
        invalidateCurrentRefresh()
        if clearSelection { writeEventsCache(nil) }
        currentSession = nil
        if account != nil { account = nil }
        if !availableCalendars.isEmpty { availableCalendars = [] }
        if !upcomingEvents.isEmpty { upcomingEvents = [] }
        lastRefreshAt = nil

        if clearSelection {
            updateSelectedCalendarIDs([])
        }
    }

    /// The route changes with the account: drop the previous account's session, calendars, events, and every load still
    /// running for it before any of them can publish, then restore with the new account's selection and route.
    /// Another provider reads Google Calendar now: its own sign-in, calendars, and cached events.
    @discardableResult
    private func reloadIfProviderChanged() -> Bool {
        let current = currentProvider
        guard current != provider else { return false }
        provider = current
        clearRuntimeState(clearSelection: false)
        selectedCalendarIDs = preferences.googleSelectedCalendarIDs(provider: currentProvider, scoped: configuredProvider != nil)
        cachedEventsSnapshot = nil
        didAttemptRestore = false
        recomputeState()
        Task { await restoreSessionIfNeeded() }
        return true
    }

    private func handleAuthSessionChanged(forceSignOut: Bool) async {
        if reloadIfProviderChanged() { return }
        guard !isDisconnecting else { return }
        didAttemptRestore = false
        if forceSignOut {
            clearRuntimeState(clearSelection: true)
            recomputeState()
            return
        }
        await restoreSessionIfNeeded()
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
        preferences.setGoogleSelectedCalendarIDs(filtered, provider: provider ?? currentProvider, scoped: configuredProvider != nil)
    }

    private func pruneSelectedCalendars() {
        updateSelectedCalendarIDs(selectedCalendarIDs, pruneUnavailable: true)
    }

    private func invalidateCurrentRefresh(cancelTask: Bool = true) {
        refreshGeneration &+= 1
        isLoadingAccountData = false
        guard cancelTask else { return }
        refreshTask?.cancel()
        refreshTask = nil
        refreshTaskID = nil
    }

    func isCurrentRefresh(_ generation: UInt64) -> Bool {
        generation == refreshGeneration
    }

}
