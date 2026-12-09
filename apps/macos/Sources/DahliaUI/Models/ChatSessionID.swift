import DahliaFoundation
import Foundation

package struct ChatSessionID: Codable, Hashable, Identifiable {
    package let rawValue: UUID

    package init(rawValue: UUID = .v7()) {
        self.rawValue = rawValue
    }

    package var id: UUID { rawValue }
}
