import DahliaFoundation
import Foundation

/// 検出されたビデオ会議の情報。
package struct DetectedMeeting: Identifiable, Codable {
    package let id: UUID
    package let title: String
    package let appName: String
    package let bundleIdentifier: String
    package let calendarEvent: CalendarEvent?

    package init(
        id: UUID = UUID(),
        title: String,
        appName: String,
        bundleIdentifier: String,
        calendarEvent: CalendarEvent?
    ) {
        self.id = id
        self.title = title
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.calendarEvent = calendarEvent
    }
}
