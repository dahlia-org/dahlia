import AppKit
import DahliaRuntimeSupport
import SwiftUI
import WebKit

/// One slides page at a time, rendered in the WebContent process so a heavy page never stops the app's MainActor.
///
/// Sends only the pages whose revision changed since the last update. The page holds no state the app cannot resend,
/// so a failed update or a crashed WebContent process reloads the page and sends everything again.
struct SlidesWebSurface: NSViewRepresentable {
    /// A new artifact sends every page again.
    let contentID: UUID
    let deck: SlidesDeck
    /// The shown page (0-based) and the page count, as the page reports them.
    var onPage: (Int, Int) -> Void = { _, _ in }

    /// A 16:9 slide: 13.333 × 7.5 in at 1 in = 72 px, the same page width as the Canvas.
    static let pageSize = CGSize(width: CanvasWebSurface.pageWidth, height: CanvasWebSurface.pageWidth * 9 / 16)

    /// The whole page always fits the view, so it grows and shrinks with the window.
    static func zoom(for size: CGSize) -> CGFloat {
        min(size.width / pageSize.width, size.height / pageSize.height)
    }

    /// Page zoom lays the page out again at the new scale, so text stays sharp and links stay clickable.
    final class WebView: WKWebView {
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            guard newSize.width > 0, newSize.height > 0 else { return }
            pageZoom = SlidesWebSurface.zoom(for: newSize)
        }

        /// The arrow keys turn pages, so the page takes the keyboard when the window opens.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "slides")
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
        view.configuration.userContentController.removeScriptMessageHandler(forName: "slides")
        view.navigationDelegate = nil
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: SlidesWebSurface
        weak var view: WKWebView?
        var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private var isReady = false
        private var sentRevisions: [UUID: Int] = [:]
        private var sentOrder: [UUID] = []
        private var sentTitle: String?
        private var sentTheme: String??
        private var sentContentID: UUID?

        init(parent: SlidesWebSurface) {
            self.parent = parent
        }

        func load() {
            guard let view, let url = Bundle.appModule.url(forResource: "slides-surface", withExtension: "html") else { return }
            isReady = false
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func send() {
            guard isReady, let view else { return }
            let deck = parent.deck
            let reset = sentContentID != parent.contentID
            if reset {
                sentRevisions.removeAll()
                sentOrder.removeAll()
                sentTitle = nil
                sentTheme = nil
            }
            let order = deck.pages.map(\.id)
            let changed = deck.pages.filter { sentRevisions[$0.id] != $0.revision }
            guard reset || !changed.isEmpty || order != sentOrder || sentTitle != deck.title || sentTheme != .some(deck.theme) else { return }
            let update: [String: Any] = [
                "reset": reset,
                "title": deck.title,
                "theme": deck.theme as Any? ?? NSNull(),
                "order": order.map { TypeID.encode($0, as: .page) },
                "pages": changed.compactMap { page -> [String: Any]? in
                    guard let body = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(page.body)) else { return nil }
                    return ["id": TypeID.encode(page.id, as: .page), "body": body]
                },
            ]
            sentRevisions = Dictionary(deck.pages.map { ($0.id, $0.revision) }) { first, _ in first }
            sentOrder = order
            sentTitle = deck.title
            sentTheme = .some(deck.theme)
            sentContentID = parent.contentID
            view.callAsyncJavaScript("window.dahliaSlides.apply(update)", arguments: ["update": update], in: nil, in: .page) { [weak self] result in
                if case .failure = result { self?.reload() }
            }
        }

        private func reload() {
            sentContentID = nil
            load()
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            switch body["type"] as? String {
            case "ready":
                isReady = true
                sentContentID = nil
                send()
            case "page":
                if let index = body["index"] as? Int, let count = body["count"] as? Int { parent.onPage(index, count) }
            default:
                break
            }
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
