import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class PiSetupModel {
    package private(set) var hasManagedPi = false
    package private(set) var isCheckingInstallation = true
    package private(set) var isReady = false
    package private(set) var errorMessage: String?
    package let preferences: PreferencesAccess

    package init(defaults: UserDefaults) {
        self.preferences = PreferencesAccess(defaults: defaults)
    }

    package func refresh(
        managedPiExists: () async -> Bool = {
            await PiBundle.managedInstallationExists()
        }
    ) async {
        let installed = await managedPiExists()
        guard !Task.isCancelled else { return }
        hasManagedPi = installed
        isReady = installed && PiBundle.usesManagedPi(preferences: preferences)
        isCheckingInstallation = false
    }

    package func install(
        installPi: (() async throws -> Void)? = nil
    ) async {
        errorMessage = nil
        do {
            if !hasManagedPi {
                if let installPi {
                    try await installPi()
                } else {
                    let release = try await PiInstaller.release(preferences: preferences)
                    try Task.checkCancellation()
                    try await PiInstaller.install(release, preferences: preferences)
                }
            }
            try Task.checkCancellation()
            preferences.set(true, for: PreferenceKey<Bool>(PiBundle.useManagedPiDefaultsKey()))
            hasManagedPi = true
            isReady = true
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}
