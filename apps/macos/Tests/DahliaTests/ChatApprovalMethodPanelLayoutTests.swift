import Foundation
@testable import Dahlia
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct ChatApprovalMethodPanelLayoutTests {
        @Test
        func usesPreferredWidthAndAdjustsOnlyAtTheWindowEdge() {
            let wideWindow = CGRect(x: -70, y: -500, width: 1280, height: 800)
            let width = ChatApprovalMethodPanelLayout.width(windowBounds: wideWindow)

            #expect(width == ChatApprovalMethodPanelLayout.preferredWidth)
            #expect(ChatApprovalMethodPanelLayout.horizontalOffset(
                windowBounds: wideWindow,
                panelWidth: width
            ) == 0)
        }

        @Test
        func fitsInsideANarrowWindow() {
            let narrowWindow = CGRect(x: -70, y: -500, width: 420, height: 700)
            let width = ChatApprovalMethodPanelLayout.width(windowBounds: narrowWindow)

            #expect(width == 388)
            #expect(ChatApprovalMethodPanelLayout.horizontalOffset(
                windowBounds: narrowWindow,
                panelWidth: width
            ) == -54)
        }
    }
#endif
