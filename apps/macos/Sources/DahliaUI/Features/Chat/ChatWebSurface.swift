import AppKit
import DahliaAI
import DahliaFoundation
import SwiftUI
import WebKit

/// The conversation, drawn in the WebContent process. A long table or a fast stream lays out there, so it never stops
/// the app's MainActor or recording.
///
/// Sends only the rows that changed since the last update, one update at a time: the next waits for `presented` (the
/// frame that showed the last one), and changes made meanwhile fold into it, so nothing queues up. If the page does not
/// answer for 2 seconds while shown, or WebContent ends, it loads again and gets every row. The rows are a projection of
/// the session, so nothing is lost; only which disclosures were open is.
struct ChatWebSurface: NSViewRepresentable {
    var resourceLocator: ResourceLocator = .unavailable
    @Environment(MainWindowOpener.self) private var windowOpener
    /// Serves attached images and agent avatars to the page.
    nonisolated static let scheme = ChatWebRow.resourceScheme

    enum Action: Equatable {
        case openThread(String)
        case stopThread(String)
        case decide(thread: String, request: String, action: Int)
    }

    enum Popover {
        case meeting(UUID)
        case reference(UUID)
    }

    /// A new conversation sends every row again.
    let contentID: AnyHashable
    let rows: [ChatWebRow]
    /// The pictures the rows show, by attachment ID.
    var images: [UUID: ChatImageAttachment] = [:]
    var baseSize: CGFloat = DahliaTypography.defaultBaseSize
    var maxWidth: CGFloat?
    var language: String?
    var linkBaseURL: URL?
    /// File previews open at the first heading instead of following the latest message.
    var scrollToTopOnReset = false
    var onOpenLink: ((URL) -> Bool)?
    var onAction: @MainActor (Action) -> Void = { _ in }
    /// The content of a popover the page asks for; nil shows nothing.
    var popover: @MainActor (Popover) -> AnyView? = { _ in nil }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> WKWebView {
        let owner = context.coordinator
        owner.openURL = { [weak owner, windowOpener] url in
            if owner?.parent.onOpenLink?(url) == true { return }
            if !windowOpener.handle(url) { NSWorkspace.shared.open(url) }
        }
        let configuration = context.coordinator.host.configuration(handler: context.coordinator)
        configuration.setURLSchemeHandler(context.coordinator.resources, forURLScheme: Self.scheme)
        configuration.userContentController.addUserScript(WKUserScript(source: """
        document.documentElement.style.setProperty('--inset', '\(ChatDesign.contentHorizontalPadding)px');
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.host.configure(view, navigation: context.coordinator)
        context.coordinator.load()
        return view
    }

    func updateNSView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.resources.images = images
        context.coordinator.contentDidChange()
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stop()
        coordinator.host.dismantle(view)
    }

    enum NavigationDecision: Equatable {
        case allow
        case cancel
        /// Cancel in the page; the app opens it (a Canvas link) or the default browser does.
        case open(URL)
    }

    /// Only the bundled page loads in the view. A clicked web or mail link opens in its app, a Canvas link in Dahlia;
    /// everything else does nothing.
    static func decision(url: URL?, isMainFrame: Bool, isLinkClick: Bool) -> NavigationDecision {
        guard let url else { return .cancel }
        if isMainFrame, url.isFileURL, !isLinkClick { return .allow }
        guard isLinkClick else { return .cancel }
        if AgentLink(url) != nil || MeetingCanvasLink.meetingID(from: url) != nil { return .open(url) }
        return ["http", "https", "mailto"].contains(url.scheme?.lowercased()) ? .open(url) : .cancel
    }

    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: ChatWebSurface
        let host = DahliaWebSurfaceHost(messageName: "chat")
        var view: WKWebView? { host.view }
        let resources: Resources
        var openURL: @MainActor (URL) -> Void = { url in
            NSWorkspace.shared.open(url)
        }

        private var isReady = false
        private var sequence = 0
        private var inFlight: (sequence: Int, changedAt: SuspendingClock.Instant)?
        private var needsReset = true
        private var sentRows: [String: ChatWebRow] = [:]
        private var sentOrder: [String] = []
        private var sentContentID: AnyHashable?
        private var sentSettings: Settings?
        private var changedAt: SuspendingClock.Instant?
        private var watchdog: WebSurfaceWatchdog { host.watchdog }
        private var shownPopover: NSPopover?
        /// Tests shorten the wait and treat an offscreen window as displayed.
        var responseTimeout = Duration.seconds(2)
        lazy var isDisplayed: @MainActor () -> Bool = { [weak self] in
            self?.view?.window?.occlusionState.contains(.visible) == true
        }

        private struct Settings: Equatable {
            let baseSize: CGFloat
            let maxWidth: CGFloat?
            let language: String
            let locale: String
            let linkBaseURL: URL?
        }

        init(parent: ChatWebSurface) {
            self.parent = parent
            self.resources = Resources(resourceLocator: parent.resourceLocator)
        }

        func load() {
            guard let view, let url = parent.resourceLocator.url(forResource: "chat-surface", withExtension: "html") else { return }
            isReady = false
            needsReset = true
            inFlight = nil
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        func stop() {
            host.stop()
            shownPopover?.close()
        }

        func contentDidChange() {
            if changedAt == nil { changedAt = .now }
            send()
        }

        private func send() {
            guard isReady, inFlight == nil, let view else { return }
            let parent = parent
            let reset = needsReset || sentContentID != parent.contentID || sentSettings?.linkBaseURL != parent.linkBaseURL
            if reset {
                sentRows.removeAll()
                sentOrder.removeAll()
            }
            let changed = parent.rows.filter { sentRows[$0.id] != $0 }
            let order = parent.rows.map(\.id)
            let settings = Settings(
                baseSize: parent.baseSize,
                maxWidth: parent.maxWidth,
                language: parent.language ?? L10n.languageCode,
                locale: Locale.current.identifier(.bcp47),
                linkBaseURL: parent.linkBaseURL
            )
            guard reset || !changed.isEmpty || order != sentOrder || settings != sentSettings else {
                changedAt = nil
                return
            }

            sequence += 1
            ApplicationDiagnostics.mark(.chat)
            let update: [String: Any] = [
                "seq": sequence,
                "reset": reset,
                "scrollToTop": reset && parent.scrollToTopOnReset,
                "order": order,
                "rows": changed.compactMap { try? JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) },
                "baseSize": settings.baseSize,
                "maxWidth": settings.maxWidth.map { $0.isFinite ? "\($0)px" : "none" } ?? "none",
                "locale": settings.locale,
                "language": settings.language,
                "linkBaseURL": settings.linkBaseURL?.absoluteString ?? "",
                "strings": [
                    "copy": L10n.copyChatMessage,
                    "copied": L10n.copied,
                    "stop": L10n.stopGenerating,
                    "expand": L10n.expand,
                    "collapse": L10n.collapse,
                    "workingFor": L10n.chatWorkingForTemplate,
                    "attachedImage": L10n.chatAttachedImage,
                    "imageUnavailable": L10n.chatImageUnavailable,
                ],
            ]
            for row in changed {
                sentRows[row.id] = row
            }
            let kept = Set(order)
            for id in sentOrder where !kept.contains(id) {
                sentRows[id] = nil
            }
            sentOrder = order
            sentContentID = parent.contentID
            sentSettings = settings
            needsReset = false
            inFlight = (sequence, changedAt ?? .now)
            changedAt = nil

            ApplicationDiagnostics.measure(.chat) {
                view.callAsyncJavaScript(
                    "window.dahliaChat.apply(update)", arguments: ["update": update], in: nil, in: .page
                ) { [weak self, sequence] result in
                    guard let self, inFlight?.sequence == sequence else { return }
                    if case .failure = result { recover() }
                }
            }
            armTimeout(for: sequence)
        }

        /// A hidden window draws nothing, so the wait counts only while the view is shown.
        private func armTimeout(for sequence: Int) {
            watchdog.arm(
                timeout: { [weak self] in self?.responseTimeout ?? .seconds(2) },
                isPending: { [weak self] in self?.inFlight?.sequence == sequence },
                isDisplayed: { [weak self] in self?.isDisplayed() == true },
                recover: { [weak self] in
                    ApplicationDiagnostics.reportWebStall(.chat)
                    self?.recover()
                }
            )
        }

        private func recover() {
            host.recoverProjection { load() }
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let event = host.message(message) else { return }
            switch event {
            case .ready:
                isReady = true
                needsReset = true
                send()
            case let .presented(sequence):
                guard let inFlight, inFlight.sequence == sequence else { return }
                ApplicationDiagnostics.recordLatency(.chat, since: inFlight.changedAt)
                self.inFlight = nil
                watchdog.stop()
                send()
            case let .copy(text):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            case let .openThread(id): parent.onAction(.openThread(id))
            case let .stopThread(id): parent.onAction(.stopThread(id))
            case let .decide(thread, request, action): parent.onAction(.decide(thread: thread, request: request, action: action))
            case let .showMeeting(id, rect): showPopover(.meeting(id), at: rect)
            case let .showReference(id, rect): showPopover(.reference(id), at: rect)
            default: break
            }
        }

        /// The page's rect is in its own top-left coordinates, which match the web view's flipped ones.
        private func showPopover(_ request: Popover, at rect: CGRect) {
            guard let view, let content = parent.popover(request) else { return }
            shownPopover?.close()
            let popover = NSPopover()
            popover.behavior = .transient
            let controller = NSHostingController(rootView: content.font(.dahliaBody))
            controller.sizingOptions = .preferredContentSize
            popover.contentViewController = controller
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
            shownPopover = popover
        }

        func webViewWebContentProcessDidTerminate(_: WKWebView) {
            ApplicationDiagnostics.reportWebStall(.chat)
            recover()
        }

        func webView(_: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            switch ChatWebSurface.decision(
                url: navigationAction.request.url,
                isMainFrame: navigationAction.targetFrame?.isMainFrame ?? false,
                isLinkClick: navigationAction.navigationType == .linkActivated
            ) {
            case .allow:
                return .allow
            case .cancel:
                return .cancel
            case let .open(url):
                openURL(url)
                return .cancel
            }
        }
    }

    /// Answers `dahlia-chat://image/<id>` from the attachments in memory and `dahlia-chat://avatar/<mascot>` from the
    /// bundled mascots, read off the MainActor.
    @MainActor final class Resources: NSObject, WKURLSchemeHandler {
        let resourceLocator: ResourceLocator

        init(resourceLocator: ResourceLocator = .unavailable) { self.resourceLocator = resourceLocator }

        var images: [UUID: ChatImageAttachment] = [:]
        private var stopped: Set<ObjectIdentifier> = []

        func webView(_: WKWebView, start task: any WKURLSchemeTask) {
            guard let url = task.request.url, let name = url.pathComponents.dropFirst().first else {
                return task.didFailWithError(URLError(.badURL))
            }
            switch url.host {
            case "image":
                guard let image = UUID(uuidString: name).flatMap({ images[$0] }) else {
                    return task.didFailWithError(URLError(.fileDoesNotExist))
                }
                respond(task, url: url, data: image.data, mimeType: image.mimeType)
            case "avatar":
                guard AgentAvatar.mascots.contains(name),
                      let file = resourceLocator.url(forResource: "AgentMascot" + name, withExtension: "webp") else {
                    return task.didFailWithError(URLError(.fileDoesNotExist))
                }
                Task {
                    let data = await Self.read(file)
                    guard !stopped.contains(ObjectIdentifier(task)) else { return }
                    if let data { respond(task, url: url, data: data, mimeType: "image/webp") } else {
                        task.didFailWithError(URLError(.cannotOpenFile))
                    }
                }
            default:
                task.didFailWithError(URLError(.unsupportedURL))
            }
        }

        @concurrent private nonisolated static func read(_ file: URL) async -> Data? {
            try? Data(contentsOf: file)
        }

        func webView(_: WKWebView, stop task: any WKURLSchemeTask) {
            stopped.insert(ObjectIdentifier(task))
        }

        private func respond(_ task: any WKURLSchemeTask, url: URL, data: Data, mimeType: String) {
            task.didReceive(URLResponse(url: url, mimeType: mimeType, expectedContentLength: data.count, textEncodingName: nil))
            task.didReceive(data)
            task.didFinish()
        }
    }

}
