import AppKit
import WebKit

@MainActor
final class AgentPreview: NSObject, NSWindowDelegate, WKNavigationDelegate {
    private let processes = AgentViewProcesses()
    private let process = AgentViewProcess()
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    private let status = NSTextField(labelWithString: "起動中…")
    private let log = NSTextView.scrollableTextView()
    private let browser: WKWebView
    private var port: Int?
    private var task: Task<Void, Never>?

    static func run() throws {
        guard let line = readLine() else { return }
        let definition = try JSONDecoder().decode(AgentViewDefinition.self, from: Data(line.utf8))
        guard definition.valid else { throw AgentViews.invalid }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let preview = AgentPreview()
        preview.show(definition)
        Task.detached {
            while readLine() != nil { await preview.focus() }
            await preview.close()
        }
        app.run()
    }

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        browser = WKWebView(frame: .zero, configuration: config)
        super.init()
        browser.navigationDelegate = self
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let controls = NSStackView(views: [status, NSButton(title: "ログ", target: self, action: #selector(toggleLog)),
                                            NSButton(title: "停止して閉じる", target: self, action: #selector(close))])
        controls.edgeInsets = NSEdgeInsets(top: 6, left: 88, bottom: 6, right: 10)
        let stack = NSStackView(views: [controls, browser, log])
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        (log.documentView as? NSTextView)?.isEditable = false
        log.heightAnchor.constraint(equalToConstant: 140).isActive = true
        log.isHidden = true
        window.contentView = stack
        window.minSize = NSSize(width: 500, height: 350)
        window.center()
    }

    private func focus() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func toggleLog() { log.isHidden.toggle() }
    @objc private func close() { window.close() }

    func windowWillClose(_: Notification) {
        browser.stopLoading()
        task?.cancel()
        Task {
            await processes.shutdown()
            exit(0)
        }
    }

    private func show(_ definition: AgentViewDefinition) {
        window.title = definition.title
        focus()
        task = Task {
            do {
                let project = URL(fileURLWithPath: definition.project, isDirectory: true)
                let url = try await processes.start(process, project: project, definition: definition)
                guard let port = url.port else { throw AgentViews.invalid }
                let rules = #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}},{"trigger":{"url-filter":"^http://127\\.0\\.0\\.1:\#(port)/"},"action":{"type":"ignore-previous-rules"}}]"#
                guard let list = try await WKContentRuleListStore.default().compileContentRuleList(
                    forIdentifier: "dahlia-bun-preview", encodedContentRuleList: rules
                ) else { throw AgentViews.invalid }
                try Task.checkCancellation()
                self.port = port
                browser.configuration.userContentController.add(list)
                browser.load(URLRequest(url: url))
                status.stringValue = "読み込み中…"
                while await updateLog() { try await Task.sleep(for: .seconds(1)) }
                status.stringValue = "終了しました"
            } catch {
                if Task.isCancelled { return }
                status.stringValue = "起動できませんでした"
                await processes.stop(process)
                _ = await updateLog(error.localizedDescription + "\n")
            }
            port = nil
            browser.loadHTMLString("", baseURL: nil)
            log.isHidden = false
        }
    }

    private func updateLog(_ prefix: String = "") async -> Bool {
        let result = await process.status()
        if let text = log.documentView as? NSTextView, text.string != prefix + result.log { text.string = prefix + result.log }
        return result.running
    }

    func webView(_: WKWebView, didFinish _: WKNavigation!) {
        guard port != nil else { return }
        status.stringValue = "実行中 · 一時コピー"
        FileHandle.standardOutput.write(Data("ready\n".utf8))
    }

    func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError _: Error) {
        guard port != nil else { return }
        status.stringValue = "読み込めません。ログを確認してください。"
        log.isHidden = false
    }

    func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let port, let url = action.request.url, action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
              url.scheme == "http", url.host == "127.0.0.1", url.port == port, url.user == nil, url.password == nil else { return .cancel }
        return .allow
    }

    func webView(_: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.isForMainFrame && response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_: WKWebView, didReceive _: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) { (.cancelAuthenticationChallenge, nil) }
}
