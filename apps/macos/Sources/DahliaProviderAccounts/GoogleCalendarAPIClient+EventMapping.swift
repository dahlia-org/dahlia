import DahliaDomain
import DahliaFoundation
import Foundation

extension GoogleCalendarAPIClient {
    static func makeEvent(
        from item: EventItem,
        calendarItem: CalendarListItem,
        calendar: Calendar = .current
    ) throws -> CalendarEvent? {
        guard let start = try item.start.resolvedDate(calendar: calendar),
              let end = try item.end.resolvedDate(calendar: calendar)
        else { return nil }
        let recurrenceId: String
        if let originalStartTime = item.originalStartTime {
            guard let resolvedRecurrenceId = try originalStartTime.resolvedRecurrenceId(calendar: calendar) else {
                throw GoogleCalendarAPIError.invalidResponse
            }
            recurrenceId = resolvedRecurrenceId
        } else {
            guard item.recurringEventId?.nilIfBlank == nil else {
                throw GoogleCalendarAPIError.invalidResponse
            }
            recurrenceId = ICalendarRecurrenceID.singleEvent
        }

        return CalendarEvent(
            id: "\(calendarItem.id)::\(item.id)",
            calendarID: calendarItem.id,
            calendarName: calendarItem.title,
            calendarColorHex: calendarItem.colorHex,
            platform: CalendarEventPlatform.googleCalendar,
            platformId: item.id,
            title: item.summary?.nilIfBlank ?? L10n.googleCalendarUntitledEvent,
            description: item.description?.nilIfBlank ?? "",
            icalUid: item.iCalUID?.nilIfBlank,
            recurrenceId: recurrenceId,
            startDate: start,
            endDate: max(end, start),
            isAllDay: item.start.date != nil,
            isFree: item.transparency == "transparent",
            hasOtherAttendees: item.hasOtherAttendees,
            isDeclined: item.isDeclinedByCurrentUser,
            isAttending: item.isCurrentUserAttending,
            responseStatus: CalendarEvent.ResponseStatus(google: item.attendees?.first(where: \.isCurrentUser)?.responseStatus),
            isOutOfOffice: item.eventType == "outOfOffice",
            participants: item.calendarParticipants,
            location: item.location,
            conferenceURI: conferenceURI(for: item),
            url: absoluteURL(from: item.htmlLink)
        )
    }

    static func conferenceURI(for item: EventItem) -> URL? {
        let entryPoints = item.conferenceData?.entryPoints.compactMap { entryPoint -> (type: String?, uri: URL)? in
            guard let uri = absoluteURL(from: entryPoint.uri) else { return nil }
            return (entryPoint.entryPointType?.lowercased(), uri)
        } ?? []
        let entryPointURIs = entryPoints.map(\.uri)
        let videoURIs = entryPoints.filter { $0.type == "video" }.map(\.uri)
        let hangoutURI = absoluteURL(from: item.hangoutLink)
        let httpsHangoutURI = hangoutURI.flatMap { $0.isHTTPS ? $0 : nil }

        return videoURIs.first(where: \.isHTTPS)
            ?? httpsHangoutURI
            ?? entryPointURIs.first(where: \.isHTTPS)
            ?? videoURIs.first
            ?? hangoutURI
            ?? entryPointURIs.first
            // Invites from Outlook and other external organizers carry no conferenceData, only the link in the text,
            // as macOS Calendar reads it.
            // Google stores the description as HTML, so a link's `&` arrives as `&amp;`.
            ?? CalendarConferenceURIExtractor.conferenceURI(
                url: nil,
                textFields: [item.description?.replacingOccurrences(of: "&amp;", with: "&"), item.location]
            )
    }

    package static func sortAndFilter(
        _ events: [CalendarEvent],
        now: Date,
        intervalEnd: Date
    ) -> [CalendarEvent] {
        events
            .filter { $0.endDate >= now && $0.startDate <= intervalEnd }
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay && !rhs.isAllDay
                }
                let titleComparison = lhs.title.localizedStandardCompare(rhs.title)
                if titleComparison != .orderedSame {
                    return titleComparison == .orderedAscending
                }
                return lhs.id < rhs.id
            }
    }

}
