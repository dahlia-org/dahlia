import DahliaDomain
import Foundation

package struct ChatThreadPage: Equatable, Sendable {
    package let threads: [ChatThreadSummary]
    package let nextCursor: String?
    package init(threads: [ChatThreadSummary], nextCursor: String?) { self.threads = threads
        self.nextCursor = nextCursor
    }
}
