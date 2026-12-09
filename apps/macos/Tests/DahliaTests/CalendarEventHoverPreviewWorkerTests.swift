@testable import DahliaCalendar
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia
    @testable import DahliaUI

    struct CalendarEventHoverPreviewWorkerTests {
        private let worker = CalendarEventHoverPreviewWorker()

        @Test(arguments: ["div", "li"])
        func eightAdjacentBlocksFitInEightLines(tag: String) async {
            let html = (1 ... 8).map { "<\(tag)>Item \($0)</\(tag)>" }.joined()
            let expected = (1 ... 8).map { "Item \($0)" }.joined(separator: "\n")
            #expect(await worker.description(from: html) == expected)
        }

        @Test(arguments: [
            "<div>First</div><div>Second</div>",
            "<div>First</div>   <div>Second</div>",
            "<div>First</div> \t <div>Second</div>",
            "<div>First<div>Second</div></div>",
            "<ul><li><div>First</div></li><li><span>Second</span></li></ul>",
        ])
        func coalescesAdjacentAndNestedStructuralBreaks(html: String) async {
            #expect(await worker.description(from: html) == "First\nSecond")
        }

        @Test(arguments: [
            "<div><p>First</p></div><div>Second</div>",
            "<div>First</div><div><p>Second</p></div>",
            "<div>First</div><div><br></div><div>Second</div>",
            "<div>First\n\nSecond</div>",
        ])
        func keepsParagraphAndExplicitGaps(html: String) async {
            #expect(await worker.description(from: html) == "First\n\nSecond")
        }

        @Test(arguments: ["&nbsp;", "&#160;", "&#xA0;", "\u{00A0}", "<span>&nbsp;</span>", " \t&nbsp; "])
        func keepsNonbreakingSpaceSpacerBlocks(spacer: String) async {
            let html = "<div>First</div><div>\(spacer)</div><div>Second</div>"
            #expect(await worker.description(from: html) == "First\n\nSecond")
        }

        @Test
        func extractsOnlyTextWithoutRenderingEmbeddedResources() async {
            let html = """
            <!DOCTYPE html SYSTEM "https://127.0.0.1:9/external.dtd">
            <html><head><link rel="stylesheet" href="https://127.0.0.1:9/styles.css">
            <style>@import url('https://127.0.0.1:9/import.css'); hidden style</style></head>
            <body><p>Agenda&nbsp;&amp; &#x1F44B;</p><img src="file:///not-a-real-image.png">
            <iframe src="https://127.0.0.1:9/frame">hidden frame</iframe>
            <script src="https://127.0.0.1:9/script.js">hidden script</script><p>Next</p></body></html>
            """
            #expect(await worker.description(from: html) == "Agenda & 👋\n\nNext")
        }

        @Test
        func boundsInputOutputAndLogicalLines() async {
            let html = "<div>" + String(repeating: "<!--padding-->", count: 6000) + "AFTER_INPUT_LIMIT</div>"
            #expect(await worker.description(from: html).isEmpty)
            let longText = String(repeating: "あ", count: 100_000)
            let preview = await worker.description(from: "<b>\(longText)</b>")
            #expect(preview.count == CalendarEventHoverPreviewWorker.maximumOutputCharacters)
            let lines = (1 ... 30).map { "Line \($0)" }.joined(separator: "\n")
            #expect(await worker.description(from: lines) == (1 ... 9).map { "Line \($0)" }.joined(separator: "\n"))
        }

        @Test
        func cancelledRequestDoesNotBuildAPreview() async {
            let task = Task { [worker] in
                withUnsafeCurrentTask { $0?.cancel() }
                return await worker.description(from: "<b>Cancelled</b>")
            }
            #expect(await task.value.isEmpty)
        }

        @Test(arguments: [
            "First line<br><br><br>Second line<br>Third line",
            "First line\n\n\nSecond line\nThird line",
            "<b>First line</b>\n\n\nSecond line<br>Third line",
            "<b>First line</b>\r\n\r\n\r\nSecond line<br>Third line",
            "<b\n>First line</b>\n\nSecond line<br>Third line",
        ])
        func descriptionKeepsLineBreaksAndCollapsesBlankLines(description: String) async {
            #expect(await worker.description(from: description) == "First line\n\nSecond line\nThird line")
        }

        @Test(arguments: ["\n", "\r\n", "\r", "\u{0085}", "\u{2028}", "\u{2029}"])
        func descriptionKeepsLogicalLineBreaks(lineEnding: String) async {
            let description = ["First line", "Second line", "Third line"].joined(separator: lineEnding)
            #expect(await worker.description(from: description) == "First line\nSecond line\nThird line")
        }

        @Test
        func descriptionKeepsAngleBracketedPlainText() async {
            let description = "Discuss <launch>\nAlice <alice@example.com> & Bob"
            #expect(await worker.description(from: description) == description)
        }

        @Test(arguments: [
            "<p>First line</p><p>Second line<br>Third line</p>",
            "<P>First line</P ><p>Second line<br>Third line</p>",
        ])
        func descriptionKeepsHTMLParagraphGaps(description: String) async {
            #expect(await worker.description(from: description) == "First line\n\nSecond line\nThird line")
        }

        @Test
        func blankDescriptionIsEmpty() async {
            #expect(await worker.description(from: " \n ").isEmpty)
        }
    }
#endif
