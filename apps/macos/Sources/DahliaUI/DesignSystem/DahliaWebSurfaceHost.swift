import AppKit
import Foundation
import WebKit

/// Owns native WebKit lifetime, frame deadlines, and recovery work for one feature surface.
@MainActor
package final class DahliaWebSurfaceHost {
    package weak var view: WKWebView?
    package let watchdog: WebSurfaceWatchdog
    package let presentation: WebSurfacePresentation
    private let messageName: String
    private var recovery: (id: UUID, task: Task<Void, Never>)?

    package init(messageName: String) {
        self.messageName = messageName
        let watchdog = WebSurfaceWatchdog()
        self.watchdog = watchdog
        presentation = WebSurfacePresentation(watchdog: watchdog)
    }

    package func configuration(handler: any WKScriptMessageHandler) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(handler, name: messageName)
        return configuration
    }

    package func configure(_ view: WKWebView, navigation: any WKNavigationDelegate) {
        self.view = view
        view.navigationDelegate = navigation
        view.underPageBackgroundColor = .clear
        // WebKit exposes the under-page color but no public switch for transparent web content on macOS.
        view.setValue(false, forKey: "drawsBackground")
    }

    package func message(_ message: WKScriptMessage) -> WebSurfaceMessage? {
        guard message.webView === view, message.frameInfo.isMainFrame, message.name == messageName else { return nil }
        return WebSurfaceMessage(message.body)
    }

    package func stop() {
        presentation.reset()
        recovery?.task.cancel()
        recovery = nil
    }

    package func dismantle(_ view: WKWebView) {
        stop()
        view.configuration.userContentController.removeScriptMessageHandler(forName: messageName)
        view.navigationDelegate = nil
        if self.view === view { self.view = nil }
    }

    package func recoverProjection(_ reload: () -> Void) {
        presentation.reset()
        reload()
    }

    /// The document owner saves accepted edits before replacing its editor; this is never a projection reload.
    @discardableResult
    package func recoverDocument(_ recover: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard recovery == nil else { return nil }
        watchdog.stop()
        let id = UUID()
        let task = Task { [weak self] in
            await recover()
            if self?.recovery?.id == id { self?.recovery = nil }
        }
        recovery = (id, task)
        return task
    }

    isolated deinit { recovery?.task.cancel() }
}
