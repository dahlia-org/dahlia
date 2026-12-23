import AppKit

struct SummaryClipboard: Decodable {
    let html: String
    let markdown: String

    @MainActor
    func write(to board: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        guard !markdown.isEmpty, !html.isEmpty,
              item.setString(html, forType: .html), item.setString(markdown, forType: .string)
        else { throw NativeError("コピーする要約がありません。") }
        board.clearContents()
        guard board.writeObjects([item]) else { throw NativeError("要約をコピーできません。") }
    }
}
