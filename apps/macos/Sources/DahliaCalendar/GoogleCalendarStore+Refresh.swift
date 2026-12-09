import CryptoKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

extension GoogleCalendarStore {
    package func events(from start: Date, to end: Date) async throws -> [CalendarEvent] {
        guard isActive, isConfigured, isAuthorized, !isDisconnecting else { throw GoogleCalendarAPIError.invalidResponse }
        let revision = readRevision
        guard let session = try await signInProvider.refreshCurrentSession() else { throw GoogleCalendarAPIError.invalidResponse }
        guard revision == readRevision, currentSession?.account.id == session.account.id else { throw CancellationError() }
        let calendars = availableCalendars.filter { selectedCalendarIDs.contains($0.id) }
        guard hasLoadedCalendarMetadata, Set(calendars.map(\.id)) == selectedCalendarIDs else {
            throw CalendarAccessError(message: "The selected calendar list has not loaded. Try again once it finishes.")
        }
        guard !calendars.isEmpty else { return [] }
        let events = try await apiClient.fetchUpcomingEvents(session: session, calendars: calendars, now: start, until: end)
        try Task.checkCancellation()
        guard revision == readRevision else { throw CancellationError() }
        return events
    }

    func performRefresh(force: Bool) async {
        guard await prepareRefresh(force: force) else { return }

        refreshGeneration &+= 1
        let generation = refreshGeneration
        beginLoadingIfNeeded()
        do {
            guard let session = try await signInProvider.refreshCurrentSession() else {
                guard isCurrentRefresh(generation) else { return }
                clearRuntimeState(clearSelection: false)
                recomputeState()
                return
            }
            guard isCurrentRefresh(generation) else { return }
            try await loadAccountData(session: session, generation: generation)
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
        guard !isDisconnecting, !isLoadingAccountData else { return false }
        guard isConfigured else {
            transitionToUnconfiguredState()
            return false
        }

        guard currentSession != nil else {
            if !didAttemptRestore {
                await restoreSessionIfNeeded(startedByRefreshTask: true)
                return false
            }

            recomputeState()
            return false
        }

        guard isAuthorized else {
            if !upcomingEvents.isEmpty { upcomingEvents = [] }
            lastRefreshAt = nil
            recomputeState()
            return false
        }

        if !force, state != .failed,
           let lastRefreshAt,
           now().timeIntervalSince(lastRefreshAt) < refreshInterval {
            recomputeStateIfNeeded()
            return false
        }

        return true
    }

}
