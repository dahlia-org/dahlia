@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import Testing
    import WebKit

    @MainActor struct AgentWebPreviewTests {
        @Test func staticPagesDisableScriptsAndResolveCompanyLinks() async throws {
            let page = Data(#"<script>document.title='unsafe'</script><a href="Aster/dashboard.HTML">Aster</a>"#.utf8)
            let preview = AgentWebPreview(content: .html(page, "dashboard.html"))
            let owner = preview.makeCoordinator()
            let webView = preview.makeView(owner)
            defer { AgentWebPreview.dismantleNSView(webView, coordinator: owner) }
            preview.load(webView, owner)
            for _ in 0 ..< 100 {
                if !webView.isLoading, webView.url != nil { break }
                try await Task.sleep(for: .milliseconds(30))
            }
            let result = try await webView.evaluateJavaScript("document.querySelector('a').href")
            #expect(result as? String == "dahlia-view://local/Aster/dashboard.HTML")
            #expect(webView.title != "unsafe")
            #expect(!webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)
            #expect(!webView.configuration.websiteDataStore.isPersistent)
        }
    }
#endif
