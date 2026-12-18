import AppKit
import DahliaDomain
import DahliaFoundation
import SwiftUI
import WebKit

/// The meeting's Canvas, rendered in the WebContent process so a heavy layout never stops the app's MainActor.
///
/// A reloaded page receives the full snapshot again.
package struct CanvasWebSurface: NSViewRepresentable {
    let contentID: UUID
    let canvas: MeetingCanvas
    let resourceURL: URL?
    let schemeHandler: @MainActor (URL) -> any WKURLSchemeHandler

    package init(contentID: UUID, canvas: MeetingCanvas, resourceURL: URL?, schemeHandler: @escaping @MainActor (URL) -> any WKURLSchemeHandler) {
        self.contentID = contentID
        self.canvas = canvas
        self.resourceURL = resourceURL
        self.schemeHandler = schemeHandler
    }

    package func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    package func makeNSView(context: Context) -> WKWebView {
        let configuration = context.coordinator.host.configuration(handler: context.coordinator)
        if let directory = resourceURL?.deletingLastPathComponent() {
            configuration.setURLSchemeHandler(schemeHandler(directory), forURLScheme: "dahlia-canvas")
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.host.configure(view, navigation: context.coordinator)
        context.coordinator.load()
        return view
    }

    package func updateNSView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.send()
    }

    package static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        coordinator.host.dismantle(view)
    }

    enum NavigationDecision: Equatable {
        case allow
        case cancel
        /// Cancel in the page and open in the default browser.
        case openInBrowser(URL)
    }

    static func decision(url: URL?, isMainFrame: Bool?, isLinkClick: Bool) -> NavigationDecision {
        guard let url else { return .cancel }
        if isMainFrame == true, url.isFileURL { return .allow }
        // kumu opens Canvas links in a new window, which has no target frame.
        if isMainFrame != false, isLinkClick, ["http", "https"].contains(url.scheme?.lowercased()) { return .openInBrowser(url) }
        return .cancel
    }

    static func navigationPolicy(for action: WKNavigationAction, openURL: (URL) -> Void) -> WKNavigationActionPolicy {
        switch decision(
            url: action.request.url,
            isMainFrame: action.targetFrame?.isMainFrame,
            isLinkClick: action.navigationType == .linkActivated && action.sourceFrame.isMainFrame
        ) {
        case .allow:
            return .allow
        case .cancel:
            return .cancel
        case let .openInBrowser(url):
            openURL(url)
            return .cancel
        }
    }

    @MainActor package final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: CanvasWebSurface
        let host = DahliaWebSurfaceHost(messageName: "canvas")
        var view: WKWebView? { host.view }
        var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private var isReady = false
        private var presentation: WebSurfacePresentation { host.presentation }
        private var sentSource: String?
        private var sentContentID: UUID?

        init(parent: CanvasWebSurface) {
            self.parent = parent
        }

        func load() {
            guard let view, let url = parent.resourceURL else { return }
            isReady = false
            presentation.reset()
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func stop() {
            isReady = false
            host.stop()
            host.view = nil
        }

        func send() {
            guard isReady, presentation.pending == nil, let view else { return }
            let canvas = parent.canvas
            let reset = sentContentID != parent.contentID
            guard reset || sentSource != canvas.source else { return }
            let update: [String: Any] = ["reset": reset, "source": canvas.source]
            sentSource = canvas.source
            sentContentID = parent.contentID
            guard let token = presentation.begin(
                isDisplayed: { [weak self] in self?.view?.window?.occlusionState.contains(.visible) == true },
                recover: { [weak self] in self?.reload() }
            ) else { return }
            view.callAsyncJavaScript(
                "await window.dahliaCanvas.apply(update);" + WebSurfacePresentation.presentedFrame,
                arguments: ["update": update, "displayed": view.window?.occlusionState.contains(.visible) == true], in: nil, in: .page
            ) { [weak self] result in
                guard let self, presentation.complete(token) else { return }
                if case .failure = result { reload() } else { send() }
            }
        }

        private func reload() {
            host.recoverProjection {
                sentContentID = nil
                load()
            }
        }

        package func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard host.message(message) == .ready else { return }
            isReady = true
            sentContentID = nil
            send()
        }

        package func webViewWebContentProcessDidTerminate(_: WKWebView) {
            reload()
        }

        package func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            CanvasWebSurface.navigationPolicy(for: navigationAction, openURL: openURL)
        }
    }
}
