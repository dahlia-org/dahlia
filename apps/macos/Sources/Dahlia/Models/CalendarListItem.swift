import Foundation

struct CalendarListItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let colorHex: String?
    let isPrimary: Bool
    var isWritable = false
}
