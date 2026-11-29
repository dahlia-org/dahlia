import Foundation

struct ChatMessagePage: Sendable {
    let messages: [ChatMessage]
    let earlierCursor: String?
    var lastItemSeq: Int64?
}
