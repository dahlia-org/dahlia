import DahliaFoundation
import Foundation

/// A disposable projection. Overflow detaches only the slow reader; the service still owns and saves the run.
package struct ChatTurnBroadcast {
    package struct ReaderOverflow: Error {}

    typealias Stream = AsyncThrowingStream<ChatTurnEvent, any Error>
    private(set) var readers: [UUID: Stream.Continuation] = [:]
    private(set) var text = ""
    private var reasoning = ""
    private var itemID: String?
    private var activity: ChatToolActivity?
    private var isCompacting = false
    private(set) var approvals: [String: ChatApprovalRequest] = [:]

    mutating func subscribe(turnID: String, onTermination: @escaping @Sendable (UUID) -> Void) -> Stream {
        let id = UUID.v7()
        let (stream, reader) = Stream.makeStream(bufferingPolicy: .bufferingOldest(256))
        reader.yield(.started(turnID: turnID))
        if isCompacting { reader.yield(.compactionStarted) }
        if let itemID {
            if !reasoning.isEmpty { reader.yield(.reasoningDelta(itemID: itemID, summaryIndex: 0, text: reasoning)) }
            if !text.isEmpty { reader.yield(.delta(itemID: itemID, text: text)) }
        }
        if let activity { reader.yield(.toolActivity(activity)) }
        for approval in approvals.values {
            reader.yield(.approvalRequested(approval))
        }
        readers[id] = reader
        reader.onTermination = { _ in onTermination(id) }
        return stream
    }

    mutating func detach(_ readerID: UUID) {
        readers[readerID] = nil
    }

    mutating func completeMessage(itemID: String, thinking: String, text: String) {
        if !thinking.isEmpty { yield(.reasoningCompleted(itemID: itemID, text: thinking)) }
        if text.isEmpty {
            // A tool-only response ends the partial message without emitting a text completion.
            clearMessage()
        } else {
            yield(.completed(itemID: itemID, text: text))
        }
        activity = nil
    }

    private mutating func clearMessage() {
        text = ""
        reasoning = ""
        itemID = nil
    }

    mutating func yield(_ event: ChatTurnEvent) {
        switch event {
        case let .delta(id, delta): itemID = id
            text += delta
        case let .reasoningDelta(id, _, delta): itemID = id
            reasoning += delta
        case .completed(itemID: .some, text: _): clearMessage()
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

    func finish(throwing error: (any Error)? = nil) {
        for reader in readers.values {
            reader.finish(throwing: error)
        }
    }
}
