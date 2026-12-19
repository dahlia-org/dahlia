#if canImport(Testing)
    import DahliaAI
    import SwiftUI
    import Testing
    @testable import DahliaUI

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
            #expect(AgentViewDraft().originalPath == nil)
            #expect(draft.originalPath == saved.path)
            draft.value.path = "work/replacement.html"
            #expect(draft.originalPath == saved.path && draft.value.id == "work/replacement.html")
        }

        @Test
        func commandSelectsAppWithoutChangingTheHomeRelativePath() {
            let draft = AgentViewDraft()
            draft.value.name = "Page"
            draft.value.path = "views/dashboard"
            #expect(!draft.value.isApp)
            draft.value.command = "npm run dev"
            #expect(draft.value.isApp && draft.value.valid)
            #expect(draft.value.path == "views/dashboard")
            draft.value.command = nil
            draft.value.path = "work/Accounts/dashboard.html"
            #expect(!draft.value.isApp && draft.value.valid)
        }
    }
#endif
