import DahliaDomain
import Foundation

/// A notification keeps the result of one run even when its thread starts another run.
package struct ChatThreadResult: Identifiable, Equatable, Sendable {
    package let id: String
    package let thread: ChatThreadSummary

    package init(id: String, thread: ChatThreadSummary) {
        self.id = id
        self.thread = thread
    }
}
