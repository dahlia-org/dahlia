import Foundation

/// Waits for one presented sequence at a time; hidden windows do not count as WebContent stalls.
@MainActor
package final class WebSurfaceWatchdog {
    private var task: Task<Void, Never>?

    package init() {}

    package func arm(
        timeout: @escaping @MainActor () -> Duration,
        isPending: @escaping @MainActor () -> Bool,
        isDisplayed: @escaping @MainActor () -> Bool,
        recover: @escaping @MainActor () -> Void
    ) {
        stop()
        task = Task {
            while !Task.isCancelled, isPending() {
                do { try await Task.sleep(for: timeout()) } catch { return }
                guard !Task.isCancelled, isPending() else { return }
                guard isDisplayed() else { continue }
                recover()
                return
            }
        }
    }

    package func stop() {
        task?.cancel()
        task = nil
    }

    isolated deinit { task?.cancel() }
}
