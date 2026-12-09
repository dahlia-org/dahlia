import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatHistoryCodec {
    static func messages(_ items: [ChatItemRecord]) throws -> [ChatMessage] {
        try messages(items.map(ChatItem.init))
    }

}
