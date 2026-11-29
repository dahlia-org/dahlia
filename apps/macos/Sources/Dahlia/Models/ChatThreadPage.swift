import Foundation

struct ChatThreadPage: Equatable {
    let threads: [ChatThreadSummary]
    let nextCursor: String?
}
