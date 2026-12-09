import Foundation

package struct CalendarListItem: Identifiable, Equatable, Sendable {
    package init(id: String, title: String, colorHex: String?, isPrimary: Bool, isWritable: Bool = false) {
        self.id = id
        self.title = title
        self.colorHex = colorHex
        self.isPrimary = isPrimary
        self.isWritable = isWritable
    }

    package let id: String
    package let title: String
    package let colorHex: String?
    package let isPrimary: Bool
    package var isWritable = false
}
