import Foundation

package struct ChatCalendarEventContext: Equatable, Sendable {
    package let icalUID: String?
    package let title: String
    package let description: String
    package let start: Date
    package let end: Date
    package init(icalUID: String?, title: String, description: String, start: Date, end: Date) {
        self.icalUID = icalUID
        self.title = title
        self.description = description
        self.start = start
        self.end = end
    }
}
