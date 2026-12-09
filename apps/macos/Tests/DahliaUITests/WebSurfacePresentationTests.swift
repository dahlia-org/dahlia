#if canImport(Testing)
    import DahliaUI
    import Testing

    @MainActor
    struct WebSurfacePresentationTests {
        @Test
        func onlyOneFrameIsAdmittedAndOldCompletionsCannotReleaseANewFrame() throws {
            let presentation = WebSurfacePresentation()
            let admitted = presentation.begin(isDisplayed: { false }, recover: {})
            let first = try #require(admitted)
            let blocked = presentation.begin(isDisplayed: { false }, recover: {})
            #expect(blocked == nil)
            presentation.reset()
            let next = presentation.begin(isDisplayed: { false }, recover: {})
            let replacement = try #require(next)
            #expect(replacement > first)
            #expect(!presentation.complete(first))
            #expect(presentation.pending == replacement)
            #expect(presentation.complete(replacement))
            #expect(presentation.pending == nil)
            #expect(!presentation.complete(replacement))
        }
    }
#endif
