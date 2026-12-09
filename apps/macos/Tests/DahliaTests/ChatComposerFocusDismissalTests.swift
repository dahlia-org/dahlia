@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct ChatComposerFocusDismissalTests {
        @Test
        func outsideClickClearsComposerFocusUnlessTheAddPanelIsOpen() {
            #expect(ChatComposer.dismissesComposerFocus(showsAddPanel: false))
            #expect(!ChatComposer.dismissesComposerFocus(showsAddPanel: true))
        }
    }
#endif
