import AppKit
import DahliaMeetingAccess
import DahliaRuntimeSupport
import SwiftUI
import WebKit

/// The meeting's Canvas, rendered in the WebContent process so a heavy layout never stops the app's MainActor.
///
/// Sends only the blocks that changed since the last update. The page holds no state the app cannot resend, so a
/// failed update or a crashed WebContent process reloads the page and sends everything again.
struct CanvasWebSurface: NSViewRepresentable {
    /// A new meeting sends every block again.
    let contentID: UUID
    let canvas: MeetingCanvas

    /// The page's fixed width: a 16:9 slide's 13.333 in at 1 px = 1 pt, so the Canvas can later be printed and exported.
    static let pageWidth = CanvasImageRenderer.pageWidth
    static let maximumZoom: CGFloat = 1.5

    /// Fits the page even in a narrow meeting column; above 1.5 the page stays centered.
    static func zoom(forWidth width: CGFloat) -> CGFloat {
        min(width / pageWidth, maximumZoom)
    }

    /// Zooms the whole page to its width. Page zoom lays the page out again at the new scale, so text stays sharp and
    /// links stay clickable; the page itself always sees a 960 px wide document.
    final class WebView: WKWebView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            guard newSize.width > 0 else { return }
            pageZoom = CanvasWebSurface.zoom(forWidth: newSize.width)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "canvas")
        let view = WebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        context.coordinator.view = view
        context.coordinator.load()
        return view
    }

    func updateNSView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.send()
    }

    static func dismantleNSView(_ view: WKWebView, coordinator _: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "canvas")
        view.navigationDelegate = nil
    }

    enum NavigationDecision: Equatable {
        case allow
        case cancel
        /// Cancel in the page and open in the default browser.
        case openInBrowser(URL)
    }

    /// Only the bundled page and the html blocks' own documents load. A link the user clicks in the page itself
    /// opens in the browser if it is http or https; links inside html blocks and every other navigation do nothing.
    static func decision(url: URL?, isMainFrame: Bool, isLinkClick: Bool) -> NavigationDecision {
        guard let url else { return .cancel }
        if isMainFrame, url.isFileURL { return .allow }
        if !isMainFrame, url.absoluteString == "about:srcdoc" { return .allow }
        if isMainFrame, isLinkClick, ["http", "https"].contains(url.scheme?.lowercased()) { return .openInBrowser(url) }
        return .cancel
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: CanvasWebSurface
        weak var view: WKWebView?
        var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private var isReady = false
        private var sentBlocks: [String: JSONValue] = [:]
        private var sentOrder: [String] = []
        private var sentTitle: String?
        private var sentContentID: UUID?

        init(parent: CanvasWebSurface) {
            self.parent = parent
        }

        func load() {
            guard let view, let url = Bundle.appModule.url(forResource: "canvas-surface", withExtension: "html") else { return }
            isReady = false
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func send() {
            guard isReady, let view else { return }
            let canvas = parent.canvas
            let reset = sentContentID != parent.contentID
            if reset {
                sentBlocks.removeAll()
                sentOrder.removeAll()
                sentTitle = nil
            }
            let order = canvas.blockIDs
            let displayBlocks = canvas.displayBlocks
            let changed = zip(order, displayBlocks).filter { sentBlocks[$0.0] != $0.1 }
            guard reset || !changed.isEmpty || order != sentOrder || sentTitle != canvas.title else { return }
            let blocks = changed.compactMap { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0.1)) }
            let update: [String: Any] = [
                "reset": reset,
                "title": canvas.title,
                "order": order,
                "blocks": blocks,
            ]
            sentBlocks = Dictionary(zip(order, displayBlocks)) { first, _ in first }
            sentOrder = order
            sentTitle = canvas.title
            sentContentID = parent.contentID
            view.callAsyncJavaScript("window.dahliaCanvas.apply(update)", arguments: ["update": update], in: nil, in: .page) { [weak self] result in
                if case .failure = result { self?.reload() }
            }
        }

        private func reload() {
            sentContentID = nil
            load()
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard (message.body as? [String: Any])?["type"] as? String == "ready" else { return }
            isReady = true
            sentContentID = nil
            send()
        }

        func webViewWebContentProcessDidTerminate(_: WKWebView) {
            reload()
        }

        func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            switch CanvasWebSurface.decision(
                url: navigationAction.request.url,
                isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                isLinkClick: navigationAction.navigationType == .linkActivated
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
    }
}
