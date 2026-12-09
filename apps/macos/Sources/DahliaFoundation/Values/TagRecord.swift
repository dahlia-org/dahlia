import Foundation

package struct TagRecord: Codable, Equatable, Identifiable, Sendable {
    package var id: Int64?
    package var name: String
    package var colorHex: String
    package var createdAt: Date

    package init(
        id: Int64? = nil,
        name: String,
        colorHex: String,
        createdAt: Date
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.createdAt = createdAt
    }
}
