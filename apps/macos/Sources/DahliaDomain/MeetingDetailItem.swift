import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// 選択中のミーティング詳細に必要なメタデータだけを保持する軽量 projection。
package struct MeetingDetailItem: Equatable, FetchableRecord, Identifiable {
    package var meetingId: UUID
    package var workspaceId: UUID
    package var projectId: UUID?
    package var projectName: String?
    package var meetingName: String
    package var meetingDescription: String
    package var status: MeetingStatus
    package var duration: TimeInterval?
    package var createdAt: Date
    package var recordingStartedAt: Date?
    package var hasSummary: Bool
    package var tags: [TagInfo]
    package var calendarEvent: CalendarEventDisplayInfo?

    package var id: UUID { meetingId }

    package var effectiveRecordingStartedAt: Date {
        recordingStartedAt ?? createdAt
    }

    private static let fieldSeparator: Character = "\u{1E}"
    private static let recordSeparator: Character = "\u{1F}"

    package init(row: Row) throws {
        meetingId = row["meetingId"]
        workspaceId = row["workspace_id"]
        projectId = row["projectId"]
        projectName = row["projectName"]
        meetingName = row["meetingName"]
        meetingDescription = row["meetingDescription"]
        status = row["status"]
        duration = row["duration"]
        createdAt = row["createdAt"]
        recordingStartedAt = row["recordingStartedAt"]
        hasSummary = row["hasSummary"]
        tags = Self.decodeTags(row["tags"])

        let calendarEventTitle: String? = row["calendarEventTitle"]
        let calendarEventDescription: String? = row["calendarEventDescription"]
        let calendarEventStart: Date? = row["calendarEventStart"]
        let calendarEventEnd: Date? = row["calendarEventEnd"]
        let calendarEventIsAllDay: Bool? = row["calendarEventIsAllDay"]
        if let calendarEventTitle,
           let calendarEventDescription,
           let calendarEventStart,
           let calendarEventEnd,
           let calendarEventIsAllDay {
            calendarEvent = CalendarEventDisplayInfo(
                title: calendarEventTitle,
                description: calendarEventDescription,
                startDate: calendarEventStart,
                endDate: calendarEventEnd,
                isAllDay: calendarEventIsAllDay
            )
        } else {
            calendarEvent = nil
        }
    }

    private static func decodeTags(_ value: String?) -> [TagInfo] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: recordSeparator, omittingEmptySubsequences: false).compactMap { entry in
            let parts = entry.split(separator: fieldSeparator, maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            return TagInfo(name: String(parts[0]), colorHex: String(parts[1]))
        }
    }
}
