import DahliaAI
import Foundation
import Observation

@MainActor
@Observable
package final class PiPackageSettingsModel {
    package var source = ""
    package private(set) var packages: [String] = []
    package private(set) var isWebAccessInstalled = false
    package private(set) var isBusy = false
    package private(set) var changeSucceeded = false
    /// The plugin an install or removal is running for.
    package private(set) var changingSource: String?
    package private(set) var errorMessage: String?
    package private(set) var errorDetails: String?
    package private(set) var didChange = false
    private var commandRevision = 0
    package let service: PiPackageService
    private let loadPackages: @Sendable () async throws -> [String]
    private let changePackage: @Sendable (String, Bool) async throws -> Void

    package init(
        service: PiPackageService,
        loadPackages: (@Sendable () async throws -> [String])? = nil,
        changePackage: (@Sendable (String, Bool) async throws -> Void)? = nil
    ) {
        self.service = service
        self.loadPackages = loadPackages ?? { try await service.packages() }
        self.changePackage = changePackage ?? { try await service.change($0, installing: $1) }
    }

    package var canInstall: Bool { !isBusy && (try? PiPackageService.source(source)) != nil }

    package func refresh(preservingCommandError: Bool = false) async {
        let revision = commandRevision
        do {
            isWebAccessInstalled = await service.isWebAccessInstalled()
            packages = try await loadPackages()
        } catch {
            if revision == commandRevision, !preservingCommandError {
                errorMessage = error.localizedDescription
                errorDetails = nil
            }
        }
    }

    package func install() {
        change(source, installing: true)
    }

    package func installWebAccess() {
        change(AgentWebAccessSettings.packageSource, installing: true)
    }

    package func remove(_ source: String) {
        change(source, installing: false)
    }

    private func change(_ source: String, installing: Bool) {
        guard !isBusy else { return }
        commandRevision += 1
        isBusy = true
        changeSucceeded = false
        changingSource = source
        errorMessage = nil
        errorDetails = nil
        // An accepted installation finishes even when its settings tab is hidden.
        Task {
            defer {
                isBusy = false
                changingSource = nil
            }
            do {
                try await changePackage(source, installing)
                changeSucceeded = true
                if installing, source == self.source { self.source = "" }
                didChange = true
            } catch {
                errorMessage = error.localizedDescription
                if case let PiPackageService.PackageError.commandFailed(detail) = error {
                    errorDetails = detail
                }
            }
            // Reads started before or during the command cannot replace its result.
            commandRevision += 1
            await refresh(preservingCommandError: !changeSucceeded)
        }
    }
}
