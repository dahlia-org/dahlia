import AppKit
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
@testable import Dahlia
@testable import DahliaCalendar
@testable import DahliaDomain
@testable import DahliaUI

let googleStoreFixtureNow = Date(timeIntervalSince1970: 1_776_384_000)

enum CacheReadInterruption: CaseIterable {
    case disconnect
    case signIn
}

let googleStoreFixtureSession = GoogleSession(
    account: GoogleCalendarAccount(
        id: "user-1",
        displayName: "Kazuki Matsuda",
        email: "kazuki@example.com"
    ),
    accessToken: "token-1",
    grantedScopes: GoogleOAuthScope.authorizationScopes(for: GoogleOAuthScope.calendar)
)

let googleStorePrimaryCalendar = CalendarListItem(
    id: "primary",
    title: "Primary",
    colorHex: "#4285F4",
    isPrimary: true
)

let googleStoreSecondaryCalendar = CalendarListItem(
    id: "team@example.com",
    title: "Team",
    colorHex: "#34A853",
    isPrimary: false
)

let googleStoreFixtureEvent = CalendarEvent(
    id: "primary::event-1",
    calendarID: "primary",
    calendarName: "Primary",
    calendarColorHex: "#4285F4",
    platformId: "event-1",
    title: "Design review",
    description: "Review draft",
    icalUid: "event-1@google.com",
    startDate: googleStoreFixtureNow.addingTimeInterval(3600),
    endDate: googleStoreFixtureNow.addingTimeInterval(7200),
    isAllDay: false,
    conferenceURI: URL(string: "https://meet.google.com/test-link")
)

func calendarEvent(id: String, calendarID: String = "primary") -> CalendarEvent {
    CalendarEvent(
        id: "\(calendarID)::\(id)",
        calendarID: calendarID,
        calendarName: "Primary",
        calendarColorHex: "#4285F4",
        platformId: id,
        title: id,
        description: "",
        icalUid: "\(id)@google.com",
        startDate: googleStoreFixtureNow.addingTimeInterval(3600),
        endDate: googleStoreFixtureNow.addingTimeInterval(7200),
        isAllDay: false,
        conferenceURI: nil
    )
}

@MainActor
final class MockGoogleCalendarSignInProvider: GoogleSignInProviding {
    var isConfigured: Bool
    private let previousSignInResult: Bool
    var suspendsPreviousSignIn = false
    private var previousSignInContinuation: CheckedContinuation<Bool, Never>?
    private(set) var didCompleteSuspendedPreviousSignInLookup = false
    var isPreviousSignInLookupPending: Bool { previousSignInContinuation != nil }
    var hasPreviousSignIn: Bool {
        get async {
            guard suspendsPreviousSignIn else { return previousSignInResult }
            let result = await withCheckedContinuation { previousSignInContinuation = $0 }
            didCompleteSuspendedPreviousSignInLookup = true
            return result
        }
    }

    func finishPreviousSignInLookup(returning result: Bool) {
        suspendsPreviousSignIn = false
        previousSignInContinuation?.resume(returning: result)
        previousSignInContinuation = nil
    }

    let sessionDidChangeNotification: Notification.Name
    var restoreResult: Result<GoogleSession, Error>
    var signInResult: Result<GoogleSession, Error>
    var refreshResult: Result<GoogleSession?, Error>
    private let suspendsDisconnect: Bool
    private var disconnectContinuation: CheckedContinuation<Void, Never>?
    var suspendsRestore: Bool
    private var restoreContinuations: [CheckedContinuation<Void, Never>] = []
    private(set) var restoreCallCount = 0
    private(set) var disconnectCallCount = 0
    private(set) var signInRequestedScopes: [Set<String>] = []

    init(
        isConfigured: Bool = true,
        hasPreviousSignIn: Bool = false,
        // Unique per mock, so a live provider reacting to another suite's workspace switch cannot reach this store.
        sessionDidChangeNotification: Notification.Name = Notification.Name("MockGoogleCalendarSignInProvider.\(UUID().uuidString)"),
        restoreResult: Result<GoogleSession, Error> = .success(googleStoreFixtureSession),
        signInResult: Result<GoogleSession, Error> = .success(googleStoreFixtureSession),
        refreshResult: Result<GoogleSession?, Error> = .success(googleStoreFixtureSession),
        suspendsDisconnect: Bool = false,
        suspendsRestore: Bool = false
    ) {
        self.isConfigured = isConfigured
        self.previousSignInResult = hasPreviousSignIn
        self.sessionDidChangeNotification = sessionDidChangeNotification
        self.restoreResult = restoreResult
        self.signInResult = signInResult
        self.refreshResult = refreshResult
        self.suspendsDisconnect = suspendsDisconnect
        self.suspendsRestore = suspendsRestore
    }

    func restorePreviousSignIn() async throws -> GoogleSession {
        restoreCallCount += 1
        if suspendsRestore {
            await withCheckedContinuation { restoreContinuations.append($0) }
        }
        return try restoreResult.get()
    }

    /// Resumes the oldest suspended restore.
    func finishRestore() {
        guard !restoreContinuations.isEmpty else { return }
        restoreContinuations.removeFirst().resume()
    }

    func signIn(presentation _: any AuthenticationWindowPresenting, requestedScopes: Set<String>) async throws -> GoogleSession {
        signInRequestedScopes.append(requestedScopes)
        return try signInResult.get()
    }

    func refreshCurrentSession() async throws -> GoogleSession? {
        try refreshResult.get()
    }

    func disconnect() async throws {
        disconnectCallCount += 1
        if suspendsDisconnect {
            await withCheckedContinuation { continuation in
                disconnectContinuation = continuation
            }
        }
    }

    func waitUntilDisconnectStarts() async {
        while disconnectCallCount == 0 {
            await Task.yield()
        }
    }

    func finishDisconnect() {
        disconnectContinuation?.resume()
        disconnectContinuation = nil
    }
}

@MainActor
final class ControllableGoogleCalendarAPIClient: GoogleCalendarAPIClientProviding {
    private let initialEvents: [CalendarEvent]
    var suspendsCalendarList: Bool
    var suspendsAllEvents = false
    var returnsAllEventsImmediately = false
    private var calendarListContinuation: CheckedContinuation<Void, Never>?
    private var pendingRequests: [CheckedContinuation<[CalendarEvent], any Error>] = []
    private(set) var fetchEventsCallCount = 0
    private(set) var fetchCalendarListCallCount = 0
    private(set) var eventCalendars: [[CalendarListItem]] = []
    var calendarListResult: Result<[CalendarListItem], Error> = .success([googleStorePrimaryCalendar])

    init(initialEvents: [CalendarEvent], suspendsCalendarList: Bool = false) {
        self.initialEvents = initialEvents
        self.suspendsCalendarList = suspendsCalendarList
    }

    func fetchCalendarList(session _: GoogleSession) async throws -> [CalendarListItem] {
        fetchCalendarListCallCount += 1
        if suspendsCalendarList {
            await withCheckedContinuation { continuation in
                calendarListContinuation = continuation
            }
            try Task.checkCancellation()
        }
        return try calendarListResult.get()
    }

    func fetchUpcomingEvents(
        session _: GoogleSession,
        calendars: [CalendarListItem],
        now _: Date,
        until _: Date
    ) async throws -> [CalendarEvent] {
        fetchEventsCallCount += 1
        eventCalendars.append(calendars)
        if returnsAllEventsImmediately || (fetchEventsCallCount == 1 && !suspendsAllEvents) {
            return initialEvents
        }
        let events = try await withCheckedThrowingContinuation { continuation in
            pendingRequests.append(continuation)
        }
        try Task.checkCancellation()
        return events
    }

    func waitForFetchEventsCallCount(_ expectedCount: Int) async {
        while fetchEventsCallCount < expectedCount {
            await Task.yield()
        }
    }

    func waitUntilCalendarListFetchStarts() async {
        while calendarListContinuation == nil {
            await Task.yield()
        }
    }

    func finishCalendarListFetch() {
        calendarListContinuation?.resume()
        calendarListContinuation = nil
    }

    func resumePendingRequest(at index: Int, with events: [CalendarEvent]) {
        pendingRequests.remove(at: index).resume(returning: events)
    }

    func failPendingRequest(at index: Int, with error: any Error = CalendarRefreshTestError.requestFailed) {
        pendingRequests.remove(at: index).resume(throwing: error)
    }
}

func temporaryCacheDirectory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "GoogleCalendarStoreTests.\(UUID().uuidString)", directoryHint: .isDirectory)
}

func googleStoreUserDefaults() -> UserDefaults {
    let suiteName = "GoogleCalendarStoreTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return defaults
}

@MainActor
func seedSelectedCalendars(_ ids: [String], defaults: UserDefaults) {
    guard let data = try? JSONEncoder().encode(ids) else {
        preconditionFailure("Static calendar identifiers must be JSON encodable")
    }
    let json = String(data: data, encoding: .utf8)
    defaults.set(json, forKey: GoogleCalendarStore.selectedCalendarIDsKey)
    defaults.set(json, forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
}

enum CalendarReadinessEntryPoint: CaseIterable {
    case startup, authChange, background
}
