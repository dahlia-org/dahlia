import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// Owns the launch task independently of the window's lifetime, including the quit barrier.
@Observable
@MainActor
package final class AppStartupModel {
    package init() {}
    package typealias Phase = AppStartupPhase

    package enum State: Equatable {
        case working(Phase)
        case failed(details: String, canContinue: Bool)
        case ready
    }

    package private(set) var state: State = .working(.preparing)
    package private(set) var isTerminating = false
    private var task: Task<Void, Never>?
    private var canCancelStartup = false
    private var readyAction: (@MainActor () -> Void)?

    package var isReady: Bool { state == .ready }

    package func start(
        onReady: @escaping @MainActor () -> Void = {},
        operation: @escaping @MainActor () async throws -> String?
    ) async {
        if let task {
            await task.value
            return
        }
        guard case .working = state, !isTerminating else { return }
        readyAction = onReady
        let task = Task { @MainActor in
            do {
                if let warning = try await operation() {
                    state = .failed(details: warning, canContinue: true)
                } else {
                    becomeReady()
                }
            } catch {
                readyAction = nil
                state = .failed(details: error.localizedDescription, canContinue: false)
            }
        }
        self.task = task
        await task.value
        self.task = nil
    }

    package func show(_ phase: Phase) {
        guard case let .working(current) = state else { return }
        // A synchronous migration callback may arrive after database preparation completes.
        guard current != .loadingWorkspaces else { return }
        state = .working(phase)
    }

    package func continueAfterWarning() {
        guard !isTerminating, case .failed(_, canContinue: true) = state else { return }
        becomeReady()
    }

    private func becomeReady() {
        state = .ready
        guard !isTerminating else { return }
        let action = readyAction
        readyAction = nil
        action?()
    }

    package func prepareForTermination() async {
        isTerminating = true
        if canCancelStartup {
            task?.cancel()
            return // Shared token refresh may ignore cancellation; discovery must not delay shutdown.
        }
        await task?.value
    }

    /// Call only after durable preparation and installation of the service shutdown handler.
    package func beginWorkspaceLoading() -> Bool {
        canCancelStartup = true
        return !isTerminating
    }

    package func cancelTermination() {
        isTerminating = false
        if isReady { becomeReady() }
    }

    package static func restoreWarning(_ outcome: BackupRestoreStartupOutcome) -> String? {
        switch outcome {
        case .none:
            nil
        case let .failed(message):
            L10n.backupRestoreFailed(message)
        case let .completed(results):
            results.contains(where: { $0.error != nil })
                ? results.map(\.localizedMessage).joined(separator: "\n")
                : nil
        }
    }
}
