import DahliaFoundation
import Foundation

package struct MeetingDateGroup: Identifiable, Equatable, Sendable {
    package let id: String
    package let title: String
    package let date: Date
    package let meetings: [MeetingSidebarItem]

    package init(
        id: String,
        title: String,
        date: Date,
        meetings: [MeetingSidebarItem]
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.meetings = meetings
    }
}

package enum MeetingDateGrouping {
    package static func searchResultGroups(from meetings: [MeetingSidebarItem]) -> [MeetingDateGroup] {
        guard !meetings.isEmpty else { return [] }
        return [
            MeetingDateGroup(
                id: "search-results",
                title: L10n.searchResults,
                date: .distantFuture,
                meetings: meetings
            ),
        ]
    }

    package static func groups(
        from meetings: [MeetingSidebarItem],
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> [MeetingDateGroup] {
        let grouped = Dictionary(grouping: meetings) { item in
            calendar.startOfDay(for: item.effectiveRecordingStartedAt)
        }

        return grouped.keys.sorted(by: >).map { day in
            MeetingDateGroup(
                id: ISO8601DateFormatter().string(from: day),
                title: title(for: day, calendar: calendar, now: now),
                date: day,
                meetings: grouped[day, default: []].sorted { lhs, rhs in
                    if lhs.effectiveRecordingStartedAt != rhs.effectiveRecordingStartedAt {
                        return lhs.effectiveRecordingStartedAt > rhs.effectiveRecordingStartedAt
                    }
                    return lhs.meetingId.uuidString > rhs.meetingId.uuidString
                }
            )
        }
    }

    /// Today, Yesterday, or the date: the label for a day in a list sorted newest first.
    package static func title(for day: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        if calendar.isDate(day, inSameDayAs: now) {
            return L10n.today
        }

        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(day, inSameDayAs: yesterday) {
            return L10n.yesterday
        }

        return day.formatted(.dateTime.year().month(.wide).day())
    }
}
