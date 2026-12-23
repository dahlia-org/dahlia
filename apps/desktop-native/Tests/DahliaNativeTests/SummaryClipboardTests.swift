import AppKit
import Testing
@testable import DahliaNative

@MainActor
@Test func copiesBothSummaryFormatsWithoutChangingGeneralClipboard() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let content = SummaryClipboard(html: "<h1>結論</h1>", markdown: "# 結論")
    try content.write(to: board)
    #expect(board.string(forType: .html) == content.html)
    #expect(board.string(forType: .string) == content.markdown)
    #expect(throws: NativeError.self) { try SummaryClipboard(html: "", markdown: "").write(to: board) }
    #expect(board.string(forType: .string) == content.markdown)
}
