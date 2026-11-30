#if canImport(Testing)
    import AppKit
    import Testing
    @testable import Dahlia

    @MainActor
    struct CalendarEventSidebarHoverCardTests {
        @Test(arguments: [
            "First line<br><br><br>Second line<br>Third line",
            "First line\n\n\nSecond line\nThird line",
            "<b>First line</b>\n\n\nSecond line<br>Third line",
            "<b>First line</b>\r\n\r\n\r\nSecond line<br>Third line",
            "<b\n>First line</b>\n\nSecond line<br>Third line",
        ])
        func descriptionKeepsLineBreaksAndCollapsesBlankLines(description: String) {
            #expect(CalendarEventSidebarHoverCard.plainDescription(from: description) == "First line\n\nSecond line\nThird line")
        }

        @Test(arguments: ["\n", "\r\n", "\r", "\u{0085}", "\u{2028}", "\u{2029}"])
        func descriptionKeepsLogicalLineBreaks(lineEnding: String) {
            let description = ["First line", "Second line", "Third line"].joined(separator: lineEnding)
            #expect(CalendarEventSidebarHoverCard.plainDescription(from: description) == "First line\nSecond line\nThird line")
        }

        @Test
        func descriptionKeepsAngleBracketedPlainText() {
            let description = "Discuss <launch>\nAlice <alice@example.com> & Bob"
            #expect(CalendarEventSidebarHoverCard.plainDescription(from: description) == description)
        }

        @Test(arguments: [
            "<p>First line</p><p>Second line<br>Third line</p>",
            "<P>First line</P ><p>Second line<br>Third line</p>",
        ])
        func descriptionKeepsHTMLParagraphGaps(description: String) {
            #expect(CalendarEventSidebarHoverCard.plainDescription(from: description) == "First line\n\nSecond line\nThird line")
        }

        @Test
        func cardWidensForLongDescriptionUpToFortyFullWidthCharacters() {
            let maximum = NSFont.dahliaSecondary.pointSize * 40 + 24
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: "") == DahliaDesign.sidebarHoverCardWidth)
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: "短い") == DahliaDesign.sidebarHoverCardWidth)
            let thirty = CalendarEventSidebarHoverCard.cardWidth(for: String(repeating: "あ", count: 30))
            #expect(thirty > DahliaDesign.sidebarHoverCardWidth && thirty < maximum)
            #expect(CalendarEventSidebarHoverCard.cardWidth(for: String(repeating: "あ", count: 80)) == maximum)
        }

        @Test
        func blankDescriptionIsEmpty() {
            #expect(CalendarEventSidebarHoverCard.plainDescription(from: " \n ").isEmpty)
        }
    }
#endif
