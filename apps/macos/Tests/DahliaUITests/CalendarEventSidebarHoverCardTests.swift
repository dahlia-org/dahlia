@testable import DahliaUI
#if canImport(Testing)
    import AppKit
    import Testing
    @testable import Dahlia

    @MainActor
    struct CalendarEventSidebarHoverCardTests {
        @Test
        func cardWidensForLongDescriptionUpToFortyFullWidthCharacters() {
            let maximum = NSFont.dahliaSecondary.pointSize * 40 + 24
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: "") == DahliaDesign.sidebarHoverCardWidth)
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: "短い") == DahliaDesign.sidebarHoverCardWidth)
            let thirty = CalendarEventSidebarHoverCard.cardWidth(for: String(repeating: "あ", count: 30))
            #expect(thirty > DahliaDesign.sidebarHoverCardWidth && thirty < maximum)
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: String(repeating: "あ", count: 80)) == maximum)
        }

    }
#endif
