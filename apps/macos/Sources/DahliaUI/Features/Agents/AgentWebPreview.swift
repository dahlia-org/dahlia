import DahliaAI
import SwiftUI
import WebKit

struct AgentWebPreview: NSViewRepresentable {
    enum Content: Equatable { case html(Data, String), app(URL) }
    let content: Content
    var navigate: (String) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView {
        makeView(context.coordinator)
    }

    func makeView(_ owner: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        if case .html = content { config.defaultWebpagePreferences.allowsContentJavaScript = false }
        let view = WKWebView(frame: .zero, configuration: config)
        owner.host.configure(view, navigation: owner)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        load(view, context.coordinator)
    }

    func load(_ view: WKWebView, _ owner: Coordinator) {
        owner.navigate = navigate
        guard owner.content != content else { return }
        owner.content = content
        switch content {
        case let .html(data, path):
            let policy = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">"#
            let base = URL(string: "dahlia-view://local/")?.appending(path: path)
            view.loadHTMLString(policy + String(decoding: data, as: UTF8.self), baseURL: base)
        case let .app(url):
            guard let port = url.port else { return }
            let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^http://127\\.0\\.0\\.1:\#(port)/"},"action":{"type":"ignore-previous-rules"}}]"#
            Task { @MainActor in
                guard let list = try? await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "agent-preview", encodedContentRuleList: rules
                ), owner.host.view === view, owner.content == content else { return }
                view.configuration.userContentController.add(list)
                view.load(URLRequest(url: url))
            }
        }
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        coordinator.host.dismantle(view)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let host = DahliaWebSurfaceHost(messageName: "unused")
        var content: Content?
        var navigate: ((String) -> Void)?

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload else { return .cancel }
            switch content {
            case .html:
                if action.navigationType == .linkActivated, url.scheme == "dahlia-view", url.host == "local" {
                    let path = String(url.path(percentEncoded: false).unicodeScalars.dropFirst())
                    if AgentViews.validHTML(path) { navigate?(path) }
                }
                return action.navigationType == .other && (url.scheme == "dahlia-view" || url.absoluteString == "about:blank") ? .allow : .cancel
            case let .app(origin):
                return url.scheme == "http" && url.host == "127.0.0.1" && url.port == origin.port &&
                    url.user == nil && url.password == nil ? .allow : .cancel
            case nil: return .cancel
            }
        }

        func webView(_: WKWebView, didReceive _: URLAuthenticationChallenge) async
            -> (URLSession.AuthChallengeDisposition, URLCredential?) { (.cancelAuthenticationChallenge, nil) }
    }
}
