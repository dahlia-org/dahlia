import Foundation

/// A replaceable projection has one outstanding frame; reloads invalidate all earlier completions.
@MainActor
package final class WebSurfacePresentation {
    private var sequence = 0
    package private(set) var pending: Int?
    private let watchdog: WebSurfaceWatchdog

    package init(watchdog: WebSurfaceWatchdog = WebSurfaceWatchdog()) { self.watchdog = watchdog }

    package func begin(
        timeout: Duration = .seconds(2),
        isDisplayed: @escaping @MainActor () -> Bool,
        recover: @escaping @MainActor () -> Void
    ) -> Int? {
        guard pending == nil else { return nil }
        sequence += 1
        let token = sequence
        pending = token
        watchdog.arm(
            timeout: { timeout },
            isPending: { [weak self] in self?.pending == token },
            isDisplayed: isDisplayed,
            recover: recover
        )
        return token
    }

    @discardableResult
    package func complete(_ token: Int) -> Bool {
        guard pending == token else { return false }
        pending = nil
        watchdog.stop()
        return true
    }

    package func reset() {
        pending = nil
        watchdog.stop()
    }

    /// Wait through a frame after applying the projection, rather than acknowledging only JS admission.
    package static let presentedFrame = """
    if (displayed) await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    return true;
    """
}
