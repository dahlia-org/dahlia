@testable import DahliaUI
#if canImport(Testing)
    import CoreGraphics
    import Testing
    @testable import Dahlia

    struct ChatAddPanelLayoutTests {
        @Test
        func opensBelowWhenThereIsRoomAndFlipsAtTheBottom() {
            let size = CGSize(width: 280, height: 114)
            #expect(ChatAddPanelLayout.offset(
                panelSize: size,
                windowBounds: CGRect(x: -20, y: -300, width: 720, height: 700)
            ).height == 38)
            #expect(ChatAddPanelLayout.offset(
                panelSize: size,
                windowBounds: CGRect(x: -20, y: -650, width: 720, height: 700)
            ).height == -122)
        }

        @Test(arguments: [CGFloat(320), 700])
        func connectorSubmenuFitsBesideTheOriginalMenu(windowWidth: CGFloat) {
            let bounds = CGRect(x: -6, y: -200, width: windowWidth, height: 360)
            let width = ChatAddPanelLayout.width(windowBounds: bounds, showsSubmenu: true)
            let size = CGSize(width: width * 2 + ChatAddPanelLayout.submenuSpacing, height: 180)
            let offset = ChatAddPanelLayout.offset(panelSize: size, windowBounds: bounds)
            #expect(width > 0)
            #expect(bounds.contains(CGRect(origin: CGPoint(x: offset.width, y: offset.height), size: size)))
        }

        @Test
        func keepsPanelWithinNarrowWindowsAndBoundsTallLists() {
            let bounds = CGRect(x: -280, y: -200, width: 320, height: 360)
            let size = CGSize(
                width: ChatAddPanelLayout.width(windowBounds: bounds),
                height: ChatAddPanelLayout.maximumHeight(windowBounds: bounds)
            )
            let offset = ChatAddPanelLayout.offset(panelSize: size, windowBounds: bounds)
            #expect(size.width == 280)
            #expect(size.height == 184)
            #expect(bounds.contains(CGRect(origin: CGPoint(x: offset.width, y: offset.height), size: size)))
        }
    }
#endif
