import AppKit
import DahliaRuntimeSupport
import SwiftUI
import WebKit

/// A bridge value that can be encoded without visiting the UI executor.
struct SlidesSurfaceUpdate: Encodable, Sendable {
    struct Page: Encodable, Sendable {
        let id: String
        let body: JSONValue
    }

    let reset: Bool
    let title: String
    let theme: JSONValue
    let order: [String]
    let pages: [Page]

    @concurrent func encoded() async throws -> String {
        try Task.checkCancellation()
        let data = try JSONEncoder().encode(self)
        try Task.checkCancellation()
        return String(decoding: data, as: UTF8.self)
    }
}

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

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "slides")
        view.navigationDelegate = nil
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: SlidesWebSurface
        weak var view: WKWebView?
        var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
        private var isReady = false
        private var sent: Snapshot?
        private var generation = 0
        private(set) var preparation: Task<Void, Never>?
        var prepare: @Sendable (SlidesSurfaceUpdate) async throws -> String = { try await $0.encoded() }

        private struct Snapshot: Equatable {
            let contentID: UUID
            let title: String
            let theme: String?
            let order: [UUID]
            let revisions: [UUID: Int]

            init(_ parent: SlidesWebSurface) {
                contentID = parent.contentID
                title = parent.deck.title
                theme = parent.deck.theme
                order = parent.deck.pages.map(\.id)
                revisions = Dictionary(parent.deck.pages.map { ($0.id, $0.revision) }) { first, _ in first }
            }
        }

        init(parent: SlidesWebSurface) {
            self.parent = parent
        }

        func load() {
            guard let view, let url = Bundle.appModule.url(forResource: "slides-surface", withExtension: "html") else { return }
            generation += 1
            sent = nil
            isReady = false
            preparation?.cancel()
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func stop() {
            generation += 1
            isReady = false
            preparation?.cancel()
            view = nil
        }

        func send() {
            guard isReady, view != nil, preparation == nil else { return }
            let snapshot = Snapshot(parent)
            guard snapshot != sent else { return }
            let reset = sent?.contentID != snapshot.contentID
            let changed = parent.deck.pages.filter { reset || sent?.revisions[$0.id] != $0.revision }
            let update = SlidesSurfaceUpdate(
                reset: reset, title: snapshot.title, theme: snapshot.theme.map(JSONValue.string) ?? .null,
                order: snapshot.order.map { TypeID.encode($0, as: .page) },
                pages: changed.map { .init(id: TypeID.encode($0.id, as: .page), body: $0.body) }
            )
            let generation = generation
            let prepare = prepare
            // One preparation at a time. Further updates coalesce in parent until this one completes.
            preparation = Task { [weak self] in
                do {
                    let json = try await prepare(update)
                    guard let self else { return }
                    preparation = nil
                    guard !Task.isCancelled, generation == self.generation, Snapshot(parent) == snapshot else {
                        send()
                        return
                    }
                    guard isReady, let view else { return }
                    sent = snapshot
                    view
                        .callAsyncJavaScript(
                            "window.dahliaSlides.apply(JSON.parse(json))",
                            arguments: ["json": json],
                            in: nil,
                            in: .page
                        ) { [weak self] result in
                            guard let self, generation == self.generation else { return }
                            if case .failure = result { reload() }
                        }
                } catch {
                    guard let self else { return }
                    preparation = nil
                    if generation != self.generation || Snapshot(parent) != snapshot { send() }
                }
            }
        }

        private func reload() {
            load()
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.webView === view, let body = message.body as? [String: Any] else { return }
            switch body["type"] as? String {
            case "ready":
                isReady = true
                sent = nil
                send()
            case "page":
                guard isReady else { return }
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
