import DahliaFoundation
import Foundation
@testable import DahliaAI

#if canImport(Testing)
    extension TestChatService {
        nonisolated static func overflowStream() -> AsyncThrowingStream<ChatTurnEvent, any Error> {
            let (stream, reader) = AsyncThrowingStream<ChatTurnEvent, any Error>.makeStream(bufferingPolicy: .bufferingOldest(256))
            var broadcast = ChatTurnBroadcast()
            broadcast.readers[.v7()] = reader
            for _ in 0 ..< 300 {
                broadcast.yield(.delta(itemID: "partial", text: "x"))
            }
            broadcast.finish()
            return stream
        }

    }
#endif
