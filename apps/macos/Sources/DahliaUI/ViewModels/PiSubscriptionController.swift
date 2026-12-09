import DahliaAI
import DahliaFoundation
import Foundation
import Observation

/// Sign-in for one Local Account subscription through Pi's own OAuth flow. Each subscription signs in independently.
@MainActor
@Observable
package final class PiSubscriptionController {
    package let subscription: PiSubscription
    package private(set) var accountStatus: PiRuntimeService.AccountStatus?
    package private(set) var models: [AIModel] = []
    package private(set) var isCheckingStatus = false
    package private(set) var isSigningIn = false
    package private(set) var isSigningOut = false
    package private(set) var errorMessage: String?

    private let service: PiRuntimeService
    private let urlOpener: any LoginURLOpening

    package init(
        subscription: PiSubscription,
        service: PiRuntimeService,
        urlOpener: any LoginURLOpening = WorkspaceLoginURLOpener()
    ) {
        self.subscription = subscription
        self.service = service
        self.urlOpener = urlOpener
    }

    package var isBusy: Bool {
        isCheckingStatus || isSigningIn || isSigningOut
    }

    package func activate() async {
        isCheckingStatus = true
        errorMessage = nil
        defer { isCheckingStatus = false }

        do {
            try Task.checkCancellation()
            models = try await service.subscriptionModels(for: subscription)
            accountStatus = .init(isAuthenticated: !models.isEmpty)
            try Task.checkCancellation()
        } catch is CancellationError {
            // SwiftUI cancels this operation when the settings screen disappears.
        } catch {
            accountStatus = nil
            models = []
            errorMessage = error.localizedDescription
        }
    }

    package func signIn() async {
        guard !isBusy else { return }
        isSigningIn = true
        errorMessage = nil

        do {
            try await service.signIn(subscription) { url in
                await self.openLoginURL(url)
            }
        } catch is CancellationError {
            // Cancelling the task closes Pi and its pending sign-in.
            isSigningIn = false
            return
        } catch {
            isSigningIn = false
            errorMessage = error.localizedDescription
            return
        }
        // Pi has saved the credential, so the new status is read even when the caller cancels from here on; otherwise
        // the saved sign-in would show as signed out until something else refreshed it.
        isSigningIn = false
        await Task { await activate() }.value
    }

    package func signOut() async {
        guard !isBusy else { return }
        isSigningOut = true
        errorMessage = nil
        defer { isSigningOut = false }

        do {
            try await service.signOut(subscription)
            await activate()
        } catch is CancellationError {
            // SwiftUI cancels this operation when the settings screen disappears.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openLoginURL(_ url: URL) -> Bool {
        urlOpener.open(url)
    }
}
