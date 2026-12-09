import Foundation

package struct ChatMessagePage: Sendable {
    package let messages: [ChatMessage]
    package let earlierCursor: String?
    package var lastItemSeq: Int64?

    package init(messages: [ChatMessage], earlierCursor: String? = nil, lastItemSeq: Int64? = nil) {
        self.messages = messages
        self.earlierCursor = earlierCursor
        self.lastItemSeq = lastItemSeq
    }
}
