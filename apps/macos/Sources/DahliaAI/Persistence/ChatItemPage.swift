import DahliaDomain
import Foundation

package struct ChatItemPage: Sendable {
    package let items: [ChatItem]
    package let nextCursor: String?
    package init(items: [ChatItem], nextCursor: String?) { self.items = items
        self.nextCursor = nextCursor
    }
}
