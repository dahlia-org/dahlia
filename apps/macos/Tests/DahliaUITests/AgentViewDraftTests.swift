#if canImport(Testing)
    import DahliaAI
    @testable import DahliaUI
    import SwiftUI
    import Testing

    @MainActor
    struct AgentViewDraftTests {
        @Test
        func dismissedFieldsKeepTheirDraftWithoutChangingTheSavedView() throws {
            let saved = AgentViewDefinition(name: "Report")
            var presented: AgentViewDraft? = AgentViewDraft(saved)
            @Bindable var draft = try #require(presented)
            let name = $draft.value.name
            name.wrappedValue = "Unsaved"
            presented = nil
            #expect(name.wrappedValue == "Unsaved")
            #expect(saved.name == "Report")
            #expect(AgentViewDraft().value.name.isEmpty)
        }

        @Test
        func projectFolderAndHTMLPathStaySeparate() {
            let draft = AgentViewDraft()
            draft.kind = .app
            #expect(draft.value.path.isEmpty)
            draft.value.path = "dashboard"
            draft.kind = .html
            #expect(draft.value.path == "index.html")
            draft.kind = .app
            #expect(draft.value.path == "dashboard")
        }
    }
#endif
