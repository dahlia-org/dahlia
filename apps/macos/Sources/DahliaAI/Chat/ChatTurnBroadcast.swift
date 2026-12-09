import Foundation

/// A disposable projection. Overflow detaches only the slow reader; the service still owns and saves the run.
package struct ChatTurnBroadcast {
    package struct ReaderOverflow: Error {}

    package typealias Continuation = AsyncThrowingStream<ChatTurnEvent, any Error>.Continuation
    package var readers: [UUID: Continuation] = [:]
    package var text = ""
    package var reasoning = ""
    package var itemID: String?
    package var activity: ChatToolActivity?
    package var isCompacting = false
    package var approvals: [String: ChatApprovalRequest] = [:]

    package mutating func yield(_ event: ChatTurnEvent) {
        switch event {
        case let .delta(id, delta): itemID = id
            text += delta
        case let .reasoningDelta(id, _, delta): itemID = id
            reasoning += delta
        case .completed(itemID: .some, text: _): text = ""
            reasoning = ""
            itemID = nil
        case .compactionStarted: isCompacting = true
        case .compactionEnded: isCompacting = false
        case let .toolActivity(value): activity = value
        case let .approvalRequested(value): approvals[value.id] = value
        case let .approvalResolved(id): approvals[id] = nil
        default: break
        }
        for (id, reader) in readers {
            switch reader.yield(event) {
            case .dropped:
                reader.finish(throwing: ReaderOverflow())
                readers[id] = nil
            case .terminated: readers[id] = nil
            case .enqueued: break
            @unknown default: break
            }
        }
    }

    package func finish(throwing error: (any Error)? = nil) {
        for reader in readers.values {
            reader.finish(throwing: error)
        }
    }

    package init(
        readers: [UUID: Continuation] = [:],
        text: String = "",
        reasoning: String = "",
        itemID: String? = nil,
        activity: ChatToolActivity? = nil,
        isCompacting: Bool = false,
        approvals: [String: ChatApprovalRequest] = [:]
    ) {
        self.readers = readers
        self.text = text
        self.reasoning = reasoning
        self.itemID = itemID
        self.activity = activity
        self.isCompacting = isCompacting
        self.approvals = approvals
    }
}
