import CryptoKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

package extension GoogleCalendarStore {
    func restoreSessionIfNeeded() async {
        await restoreSessionIfNeeded(startedByRefreshTask: false)
    }

    /// Startup constructs the store before the account migration copies its saved calendar selection.
    func reloadSelectedCalendarsAfterMigration() {
        let ids = preferences.googleSelectedCalendarIDs(provider: currentProvider, scoped: configuredProvider != nil)
        if selectedCalendarIDs != ids {
            readRevision &+= 1
            selectedCalendarIDs = ids
        }
    }

    internal func restoreSessionIfNeeded(startedByRefreshTask: Bool) async {
        guard isActive, !isDisconnecting, !didAttemptRestore else { return }
        didAttemptRestore = true

        guard isConfigured else {
            transitionToUnconfiguredState()
            return
        }

        let generation = beginAccountDataLoad(cancelRefreshTask: !startedByRefreshTask)
        defer {
            if isCurrentRefresh(generation) { isLoadingAccountData = false }
        }
        let hasPreviousSignIn = await signInProvider.hasPreviousSignIn
        guard isCurrentRefresh(generation) else { return }
        guard hasPreviousSignIn else {
            clearRuntimeState(clearSelection: false)
            recomputeState()
            return
        }
        do {
            let session = try await signInProvider.restorePreviousSignIn()
            guard isCurrentRefresh(generation) else { return }
            applySession(session)
            if session.hasScopes(GoogleOAuthScope.calendar), upcomingEvents.isEmpty, !selectedCalendarIDs.isEmpty,
               let url = eventsCacheURL() {
                let cached = await cachedEventsLoader(url)
                guard isCurrentRefresh(generation) else { return }
                cachedEventsSnapshot = cached
                let currentDate = now()
                upcomingEvents = cached.filter { $0.endDate > currentDate && selectedCalendarIDs.contains($0.calendarID) }
            }
            try await loadAccountData(session: session, generation: generation)
        } catch GoogleSignInError.noPreviousSignIn {
            guard isCurrentRefresh(generation) else { return }
            clearRuntimeState(clearSelection: false)
            recomputeState()
        } catch {
            guard isCurrentRefresh(generation) else { return }
            didAttemptRestore = false
            handle(error)
            clearRuntimeState(clearSelection: false)
            recomputeStateIfNeeded()
        }
    }

    func signIn() async {
        guard isActive else { return }
        guard !isDisconnecting else { return }
        guard isConfigured else {
            transitionToUnconfiguredState()
            return
        }

        guard let presentingWindow = presentingWindowProvider() else {
            handle(GoogleSignInError.missingPresentingWindow)
            return
        }

        let generation = beginAccountDataLoad()
        defer { isLoadingAccountData = false }
        do {
            let session = try await signInProvider.signIn(
                withPresentingWindow: presentingWindow,
                requestedScopes: GoogleOAuthScope.calendar
            )
            guard isCurrentRefresh(generation) else { return }
            try await loadAccountData(session: session, generation: generation)
        } catch {
            guard isCurrentRefresh(generation) else { return }
            handle(error)
            recomputeStateIfNeeded()
        }
    }

    func disconnect() async {
        guard !isDisconnecting else { return }
        isDisconnecting = true
        clearRuntimeState(clearSelection: true)
        let generation = refreshGeneration
        beginLoading()
        defer { isDisconnecting = false }
        do {
            try await signInProvider.disconnect()
        } catch {
            guard isCurrentRefresh(generation) else { return }
            handle(error)
        }

        guard isCurrentRefresh(generation) else { return }
        recomputeState()
    }

}
