import DahliaFoundation
import Foundation

package struct SummaryVersion: Decodable, Identifiable, Sendable {
    package var id: Int { version }
    package let version: Int
    package let title: String
    package let savedAt: Date
    package let metadata: SummaryMetadata?
    package var document: String?
}
