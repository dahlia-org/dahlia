@testable import DahliaUI
#if canImport(Testing)
    import Testing
    @testable import Dahlia

    struct SettingsInfoPresentationTests {
        @Test
        func hoverPreviewClosesOnExit() {
            var presentation = SettingsInfoPresentation.hidden
            presentation.updateHover(true)
            #expect(presentation == .hover)
            presentation.updateHover(false)
            #expect(presentation == .hidden)
        }

        @Test(arguments: [false, true])
        func explicitActivationSurvivesPointerMovement(wasHovering: Bool) {
            var presentation = SettingsInfoPresentation.hidden
            presentation.updateHover(wasHovering)
            presentation = .activated
            presentation.updateHover(false)
            #expect(presentation == .activated)
            presentation.updateHover(true)
            #expect(presentation == .activated)
        }

        @Test
        func dismissalAllowsAnotherHoverPreview() {
            var presentation = SettingsInfoPresentation.activated
            presentation = .hidden
            presentation.updateHover(true)
            #expect(presentation == .hover)
            presentation.updateHover(false)
            #expect(presentation == .hidden)
        }
    }
#endif
