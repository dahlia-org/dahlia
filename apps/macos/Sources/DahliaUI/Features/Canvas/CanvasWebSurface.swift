import AppKit
import DahliaDomain
import DahliaFoundation
import SwiftUI
import WebKit

/// The meeting's Canvas, rendered in the WebContent process so a heavy layout never stops the app's MainActor.
///
/// Sends only the blocks that changed since the last update. The page holds no state the app cannot resend, so a
/// failed update or a crashed WebContent process reloads the page and sends everything again.
package struct CanvasWebSurface: NSViewRepresentable {
    /// A new meeting sends every block again.
    let contentID: UUID
    let canvas: MeetingCanvas
    let resourceURL: URL?

    package init(contentID: UUID, canvas: MeetingCanvas, resourceURL: URL?) {
        self.contentID = contentID
        self.canvas = canvas
        self.resourceURL = resourceURL
    }

    /// The page's fixed width: a 16:9 slide's 13.333 in at 1 px = 1 pt, so the Canvas can later be printed and exported.
    package static let pageWidth = MeetingCanvas.pageWidth
    package static let maximumZoom: CGFloat = 1.5

    /// Fits the page even in a narrow meeting column; above 1.5 the page stays centered.
    static func zoom(forWidth width: CGFloat) -> CGFloat {
        min(width / pageWidth, maximumZoom)
    }

    /// Zooms the whole page to its width. Page zoom lays the page out again at the new scale, so text stays sharp and
    /// links stay clickable; the page itself always sees a 960 px wide document.
    package final class WebView: WKWebView {
        override package func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            guard newSize.width > 0 else { return }
            pageZoom = CanvasWebSurface.zoom(forWidth: newSize.width)
        }
    }

    package func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    package func makeNSView(context: Context) -> WKWebView {
        let configuration = DahliaWebSurface.configuration(handler: context.coordinator, name: "canvas")
        let view = WebView(frame: .zero, configuration: configuration)
        DahliaWebSurface.configure(view, navigation: context.coordinator)
        context.coordinator.view = view
        context.coordinator.load()
        return view
    }

    package func updateNSView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.send()
    }

    package static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        DahliaWebSurface.dismantle(view, messageName: "canvas")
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

    @MainActor package final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: CanvasWebSurface
        weak var view: WKWebView?
        var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private var isReady = false
        private let presentation = WebSurfacePresentation()
        private var sentBlocks: [String: JSONValue] = [:]
        private var sentOrder: [String] = []
        private var sentTitle: String?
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
            presentation.reset()
            view = nil
        }

        func send() {
            guard isReady, presentation.pending == nil, let view else { return }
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
            sentContentID = nil
            load()
        }

        package func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.webView === view, message.frameInfo.isMainFrame,
                  WebSurfaceMessage(message.body) == .ready else { return }
            isReady = true
            sentContentID = nil
            send()
        }

        package func webViewWebContentProcessDidTerminate(_: WKWebView) {
            reload()
        }

        package func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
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
