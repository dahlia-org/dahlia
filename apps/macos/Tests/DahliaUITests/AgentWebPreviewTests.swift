@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import DahliaFoundation
    import Testing
    import WebKit

    @MainActor struct AgentWebPreviewTests {
        @Test func evidenceLinksNavigateInTheSameAgentAndExternalLinksUseTheRouter() async throws {
            let page = Data(#"<a id="evidence" href="evidence/meeting.md">Evidence</a><a id="web" href="https://example.com">Web</a>"#.utf8)
            let base = try #require(AgentLink(directory: "analyst", filePath: "work/Accounts/Aster/dashboard.html"))
            var selected: String?
            let preview = AgentWebPreview(content: .html(page, base.url)) { selected = $0 }
            let owner = preview.makeCoordinator()
            let webView = preview.makeView(owner)
            defer { AgentWebPreview.dismantleNSView(webView, coordinator: owner) }
            preview.load(webView, owner)
            try #require(await pollUntil { !webView.isLoading && webView.url != nil })
            _ = try await webView.evaluateJavaScript("document.getElementById('evidence').click()")
            #expect(await pollUntil { selected == "work/Accounts/Aster/evidence/meeting.md" })
            var external: URL?
            owner.openURL = { external = $0 }
            _ = try await webView.evaluateJavaScript("document.getElementById('web').click()")
            #expect(await pollUntil { external?.host == "example.com" })
        }

        @Test func staticPagesDisableScriptsAndResolveCompanyLinks() async throws {
            let page = Data(#"<script>document.title='unsafe'</script><a href="Aster/dashboard.HTML">Aster</a>"#.utf8)
            let base = try #require(AgentLink(directory: "analyst", filePath: "work/dashboard.html"))
            let preview = AgentWebPreview(content: .html(page, base.url))
            let owner = preview.makeCoordinator()
            let webView = preview.makeView(owner)
            defer { AgentWebPreview.dismantleNSView(webView, coordinator: owner) }
            preview.load(webView, owner)
            try #require(await pollUntil { !webView.isLoading && webView.url != nil })
            let result = try await webView.evaluateJavaScript("document.querySelector('a').href")
            #expect(result as? String == "dahlia://agents/analyst/view/work/Aster/dashboard.HTML")
            #expect(webView.title != "unsafe")
            #expect(!webView.configuration.defaultWebpagePreferences.allowsContentJavaScript)
            #expect(!webView.configuration.websiteDataStore.isPersistent)
        }
    }
#endif
