@testable import DahliaAI

#if canImport(Testing)
    extension TestChatService {
        nonisolated static func overflowStream() -> AsyncThrowingStream<ChatTurnEvent, any Error> {
            var broadcast = ChatTurnBroadcast()
            let stream = broadcast.subscribe(turnID: "overflow") { _ in }
            for _ in 0 ..< 300 {
                broadcast.yield(.delta(itemID: "partial", text: "x"))
            }
            broadcast.finish()
            return stream
        }

    }
#endif
