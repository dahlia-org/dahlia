import AppKit
import DahliaFoundation
import SwiftUI
import WebKit

package struct DocumentWebEditor: NSViewRepresentable {
    let resourceURL: URL?
    let checkpoint: String
    let receivedUpdate: String
    let receivedVector: String
    let editable: Bool
    let onUpdate: @MainActor (String, String?) -> Void
    let onError: @MainActor (String) -> Void
    let onFocus: @MainActor (Bool) -> Void
    let onAttachFlush: @MainActor (@escaping @MainActor () async throws -> Void) -> Void

    var onProcessTermination: @MainActor () async -> Void = {}

    static let maximumContentHeight: CGFloat = 4096

    var onHeight: (@MainActor (CGFloat) -> Void)?

    package init(
        resourceURL: URL?,
        checkpoint: String,
        receivedUpdate: String,
        receivedVector: String,
        editable: Bool,
        onUpdate: @escaping @MainActor (String, String?) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onFocus: @escaping @MainActor (Bool) -> Void,
        onAttachFlush: @escaping @MainActor (@escaping @MainActor () async throws -> Void) -> Void,
        onProcessTermination: @escaping @MainActor () async -> Void = {},
        onHeight: (@MainActor (CGFloat) -> Void)? = nil
    ) {
        self.resourceURL = resourceURL
        self.checkpoint = checkpoint
        self.receivedUpdate = receivedUpdate
        self.receivedVector = receivedVector
        self.editable = editable
        self.onUpdate = onUpdate
        self.onError = onError
        self.onFocus = onFocus
        self.onAttachFlush = onAttachFlush
        self.onProcessTermination = onProcessTermination
        self.onHeight = onHeight
    }

    package func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    package func makeNSView(context: Context) -> WKWebView {
        let configuration = DahliaWebSurface.configuration(handler: context.coordinator, name: "document")
        if onHeight != nil {
            configuration.userContentController.addUserScript(WKUserScript(source: """
            const style = document.createElement('style');
            style.textContent = '#editor .dahlia-document { min-height: 264px; } html { overflow: hidden; }';
            document.head.appendChild(style);
            let scheduled = false;
            new ResizeObserver(() => {
                if (scheduled) return;
                scheduled = true;
                requestAnimationFrame(() => {
                    scheduled = false;
                    const height = Math.ceil(document.body.getBoundingClientRect().height);
                    document.documentElement.style.overflowY = height > \(Self.maximumContentHeight) ? 'auto' : 'hidden';
                    window.webkit.messageHandlers.document.postMessage({type: 'height', height: String(height)});
                });
            }).observe(document.body);
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        DahliaWebSurface.configure(view, navigation: context.coordinator)
        context.coordinator.view = view
        context.coordinator.startKeyboardMonitoring()
        let coordinator = context.coordinator
        onAttachFlush { [weak coordinator] in
            guard let coordinator, let view = coordinator.view else { return }
            try await coordinator.flush(view)
        }
        if let url = resourceURL {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return view
    }

    package func updateNSView(_: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update()
    }

    package static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.stopKeyboardMonitoring()
        Task {
            try? await coordinator.flush(view)
            DahliaWebSurface.dismantle(view, messageName: "document")
        }
    }

    @MainActor package final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: DocumentWebEditor
        weak var view: WKWebView?
        private var ready = false
        private var recovery: Task<Void, Never>?
        private var lastUpdate = ""
        private var lastVector = ""
        private var flushing: Task<Void, Error>?
        private var keyboardMonitor: Any?

        init(parent: DocumentWebEditor) { self.parent = parent }

        func startKeyboardMonitoring() {
            keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return handleKeyDown(event)
            }
        }

        func stopKeyboardMonitoring() {
            recovery?.cancel()
            recovery = nil
            if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
            keyboardMonitor = nil
        }

        func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            guard parent.editable, let view, let window = view.window, event.window === window,
                  let responder = window.firstResponder as? NSView, responder.isDescendant(of: view),
                  event.charactersIgnoringModifiers?.lowercased() == "b",
                  event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command
            else { return event }
            // Deliver to WebKit before SwiftUI's sidebar key equivalent consumes it.
            responder.keyDown(with: event)
            return nil
        }

        package func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.webView === view, message.frameInfo.isMainFrame, let body = message.body as? [String: String] else { return }
            receive(body)
        }

        func receive(_ body: [String: String]) {
            guard let event = WebSurfaceMessage(body) else { return }
            switch event {
            case .ready:
                ready = true
                view?.callAsyncJavaScript(
                    "window.dahliaDocument.open(checkpoint, editable, placeholder)",
                    arguments: ["checkpoint": parent.checkpoint, "editable": parent.editable, "placeholder": L10n.notesPlaceholder],
                    in: nil,
                    in: .page,
                    completionHandler: nil
                )
                update()
            case let .update(update, recovery): parent.onUpdate(update, recovery)
            case let .error(message): parent.onError(message)
            case let .height(height): parent.onHeight?(min(CGFloat(height), DocumentWebEditor.maximumContentHeight))
            case let .focus(focused): parent.onFocus(focused)
            case let .link(url): NSWorkspace.shared.open(url)
            default: break
            }
        }

        func flush(_ view: WKWebView) async throws {
            guard ready else { return }
            if let flushing { return try await flushing.value }
            let task = Task {
                let value = try await view.callAsyncJavaScript("return window.dahliaDocument.drain()", arguments: [:], in: nil, contentWorld: .page)
                if let batch = value as? [String: String], let update = batch["update"] { parent.onUpdate(update, batch["recovery"]) }
            }
            flushing = task
            defer { flushing = nil }
            try await task.value
        }

        func update() {
            guard ready else { return }
            view?.callAsyncJavaScript(
                "window.dahliaDocument.setEditable(editable)",
                arguments: ["editable": parent.editable],
                in: nil,
                in: .page,
                completionHandler: nil
            )
            guard let view, !parent.receivedUpdate.isEmpty, parent.receivedUpdate != lastUpdate || parent.receivedVector != lastVector else { return }
            lastUpdate = parent.receivedUpdate
            lastVector = parent.receivedVector
            view.callAsyncJavaScript(
                "window.dahliaDocument.receive(update, vector)",
                arguments: ["update": parent.receivedUpdate, "vector": parent.receivedVector],
                in: nil,
                in: .page,
                completionHandler: nil
            )
        }

        package func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            guard webView === view, recovery == nil else { return }
            ready = false
            parent.onFocus(false)
            recovery = Task { [weak self] in
                guard let self else { return }
                await parent.onProcessTermination()
                recovery = nil
            }
        }

        package func webView(
            _: WKWebView,
            decidePolicyFor action: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            decisionHandler(action.navigationType == .other && action.request.url?.lastPathComponent == "document-editor.html" ? .allow : .cancel)
        }
    }
}
