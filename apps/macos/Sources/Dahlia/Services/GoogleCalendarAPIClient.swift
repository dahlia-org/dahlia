import Foundation

enum GoogleCalendarAPIError: LocalizedError {
    case invalidResponse
    case httpError(statusCode: Int, detail: String)
    /// A Unity Catalog failure that the Databricks connection proxy returns as an HTTP 200 JSON-RPC error.
    case proxyError(errorCode: String, message: String)
    case proxyGoogleAuthenticationRequired
    case invalidCalendarDate(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            L10n.googleCalendarUnexpectedResponse
        case let .httpError(statusCode, detail):
            L10n.googleCalendarHTTPError(statusCode, detail)
        case let .proxyError(_, message):
            L10n.googleCalendarDatabricksProxyError(message)
        case .proxyGoogleAuthenticationRequired:
            L10n.googleDatabricksReauthenticationRequired
        case let .invalidCalendarDate(value):
            L10n.googleCalendarInvalidDate(value)
        }
    }

    /// Google's own error body (`{"error":{"code":…,"message":…}}`), which the Databricks proxy forwards unchanged;
    /// Databricks' errors are `{"error_code":…}` or plain text.
    var isGoogleError: Bool {
        guard case let .httpError(_, detail) = self else { return false }
        return (try? JSONDecoder().decode(GoogleErrorBody.self, from: Data(detail.utf8))) != nil
    }
}

private struct GoogleErrorBody: Decodable {
    struct Failure: Decodable {
        let code: Int
    }

    let error: Failure
}

private struct DatabricksErrorBody: Decodable {
    let errorCode: String
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case errorCode = "error_code"
        case message
    }
}

/// `{"jsonrpc":"2.0","error":{"code":-32600,"message":"{\"error_code\":\"UNAUTHENTICATED\",\"message\":\"…\"}"}}`
/// (observed 2026-11-06 for a user without a Google credential on the connection).
private struct ProxyErrorEnvelope: Decodable {
    struct Failure: Decodable {
        let message: String?
    }

    let jsonrpc: String
    let error: Failure

    var apiError: GoogleCalendarAPIError {
        let message = error.message ?? ""
        let body = try? JSONDecoder().decode(DatabricksErrorBody.self, from: Data(message.utf8))
        return .proxyError(errorCode: body?.errorCode ?? "", message: body?.message ?? message)
    }
}

@MainActor
protocol GoogleCalendarAPIClientProviding: AnyObject {
    func fetchCalendarList(session: GoogleSession) async throws -> [CalendarListItem]
    func fetchUpcomingEvents(
        session: GoogleSession,
        calendars: [CalendarListItem],
        now: Date,
        daysAhead: Int
    ) async throws -> [CalendarEvent]
}

@MainActor
final class GoogleCalendarAPIClient: GoogleCalendarAPIClientProviding {
    nonisolated static let googleAPIBaseURL = URL(string: "https://www.googleapis.com/")!

    private let session: URLSession
    private let calendar: Calendar

    init(session: URLSession = .shared, calendar: Calendar = .current) {
        self.session = session
        self.calendar = calendar
    }

    func fetchCalendarList(session googleSession: GoogleSession) async throws -> [CalendarListItem] {
        var components = URLComponents(string: googleSession.apiBaseURL.absoluteString + "calendar/v3/users/me/calendarList")
        let queryItems = [
            URLQueryItem(name: "minAccessRole", value: "reader"),
            URLQueryItem(name: "showDeleted", value: "false"),
        ]

        var items: [CalendarListItemPayload] = []
        var pageToken: String?
        repeat {
            components?.queryItems = queryItems + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let data = try await request(url: Self.url(from: components), accessToken: googleSession.accessToken)
            let response = try JSONDecoder().decode(CalendarListResponse.self, from: data)
            items += response.items
            pageToken = response.nextPageToken
        } while pageToken != nil
        return items
            .filter { !$0.deleted }
            .map {
                CalendarListItem(
                    id: $0.id,
                    title: $0.summaryOverride?.nilIfBlank ?? $0.summary?.nilIfBlank ?? $0.id,
                    colorHex: $0.backgroundColor,
                    isPrimary: $0.primary
                )
            }
            .sorted { lhs, rhs in
                if lhs.isPrimary != rhs.isPrimary {
                    return lhs.isPrimary && !rhs.isPrimary
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
    }

    func fetchUpcomingEvents(
        session googleSession: GoogleSession,
        calendars: [CalendarListItem],
        now: Date,
        daysAhead: Int = 7
    ) async throws -> [CalendarEvent] {
        let intervalEnd = calendar.date(byAdding: .day, value: daysAhead, to: now) ?? now
        let calendarRef = calendar

        let fetchResults = try await withThrowingTaskGroup(
            of: (CalendarListItem, [EventItem]).self,
            returning: [(CalendarListItem, [EventItem])].self
        ) { group in
            for calendarItem in calendars {
                group.addTask {
                    let items = try await Self.requestEvents(
                        for: calendarItem,
                        googleSession: googleSession,
                        now: now,
                        intervalEnd: intervalEnd,
                        session: self.session
                    )
                    return (calendarItem, items)
                }
            }

            var results: [(CalendarListItem, [EventItem])] = []
            for try await result in group {
                results.append(result)
            }
            return results
        }

        var events: [CalendarEvent] = []
        for (calendarItem, items) in fetchResults {
            let calendarEvents = try items
                .filter { Self.includedEventTypesForUpcomingEvents.contains($0.eventType ?? "default") }
                .compactMap { try Self.makeEvent(from: $0, calendarItem: calendarItem, calendar: calendarRef) }
            events.append(contentsOf: calendarEvents)
        }

        return Self.sortAndFilter(events, now: now, intervalEnd: intervalEnd)
    }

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

    static func sortAndFilter(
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

    private static func requestEvents(
        for calendarItem: CalendarListItem,
        googleSession: GoogleSession,
        now: Date,
        intervalEnd: Date,
        session: URLSession
    ) async throws -> [EventItem] {
        guard let encodedCalendarID = calendarItem.id.addingPercentEncoding(withAllowedCharacters: .calendarAPIPathComponentAllowed),
              let components = URLComponents(
                  string: googleSession.apiBaseURL.absoluteString + "calendar/v3/calendars/\(encodedCalendarID)/events"
              )
        else {
            throw GoogleCalendarAPIError.invalidResponse
        }

        var queryComponents = components
        let queryItems = [
            URLQueryItem(name: "singleEvents", value: "true"),
            URLQueryItem(name: "orderBy", value: "startTime"),
            URLQueryItem(name: "showDeleted", value: "false"),
            URLQueryItem(name: "timeMin", value: now.ISO8601Format()),
            URLQueryItem(name: "timeMax", value: intervalEnd.ISO8601Format()),
            URLQueryItem(name: "maxResults", value: "250"),
        ]

        // Event types are filtered after decoding, so excluded types can fill a page; follow every page.
        var items: [EventItem] = []
        var pageToken: String?
        repeat {
            queryComponents.queryItems = queryItems + (pageToken.map { [URLQueryItem(name: "pageToken", value: $0)] } ?? [])
            let url = try Self.url(from: queryComponents)
            let data = try await authorizedGet(url: url, accessToken: googleSession.accessToken, session: session)
            let response = try JSONDecoder().decode(EventListResponse.self, from: data)
            items += response.items
            pageToken = response.nextPageToken
        } while pageToken != nil
        return items
    }

    private func request(url: URL, accessToken: String) async throws -> Data {
        try await Self.authorizedGet(url: url, accessToken: accessToken, session: session)
    }

    nonisolated static func authorizedGet(url: URL, accessToken: String, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var retriedGoogleAuthentication = false
        while true {
            try Task.checkCancellation()
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw GoogleCalendarAPIError.invalidResponse
            }
            // Check proxy failures before lenient list decoding can interpret them as an empty result.
            do {
                try checkProxyError(in: data, url: url, statusCode: httpResponse.statusCode)
            } catch GoogleCalendarAPIError.proxyGoogleAuthenticationRequired where !retriedGoogleAuthentication {
                // UC can transiently forward a Google 401; retry this read once before requesting reauthentication.
                retriedGoogleAuthentication = true
                continue
            }
            guard (200 ... 299).contains(httpResponse.statusCode) else {
                let detail = String(data: data, encoding: .utf8) ?? ""
                throw GoogleCalendarAPIError.httpError(statusCode: httpResponse.statusCode, detail: detail)
            }
            return data
        }
    }

    nonisolated static func checkProxyError(in data: Data, url: URL, statusCode: Int) throws {
        guard url.host() != googleAPIBaseURL.host() else { return }
        if let envelope = try? JSONDecoder().decode(ProxyErrorEnvelope.self, from: data) {
            throw envelope.apiError
        }
        // A Google 401 means the proxy's downstream credential failed, not the Databricks bearer token.
        if statusCode == 401, (try? JSONDecoder().decode(GoogleErrorBody.self, from: data))?.error.code == 401 {
            throw GoogleCalendarAPIError.proxyGoogleAuthenticationRequired
        }
    }

    private static func url(from components: URLComponents?) throws -> URL {
        guard let url = components?.url else {
            throw GoogleCalendarAPIError.invalidResponse
        }
        return url
    }

    private static func absoluteURL(from value: String?) -> URL? {
        guard let value = value?.nilIfBlank,
              let url = URL(string: value),
              let scheme = url.scheme?.lowercased().nilIfBlank,
              !(["http", "https"].contains(scheme) && url.host?.nilIfBlank == nil)
        else { return nil }
        return url
    }
}

extension GoogleCalendarAPIClient {
    /// Filtered after decoding: the Databricks connection proxy forwards only the last of repeated query parameters,
    /// so `eventTypes=a&eventTypes=b` would reach Google as `eventTypes=b`.
    private static let includedEventTypesForUpcomingEvents: Set = [
        "default",
        "focusTime",
        "fromGmail",
        "outOfOffice",
    ]

    struct CalendarListResponse: Decodable {
        let items: [CalendarListItemPayload]
        let nextPageToken: String?

        private enum CodingKeys: String, CodingKey {
            case items
            case nextPageToken
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decodeIfPresent([CalendarListItemPayload].self, forKey: .items) ?? []
            nextPageToken = try container.decodeIfPresent(String.self, forKey: .nextPageToken)
        }
    }

    struct CalendarListItemPayload: Decodable {
        let id: String
        let summary: String?
        let summaryOverride: String?
        let backgroundColor: String?
        let primary: Bool
        let deleted: Bool

        private enum CodingKeys: String, CodingKey {
            case id
            case summary
            case summaryOverride
            case backgroundColor
            case primary
            case deleted
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            summary = try container.decodeIfPresent(String.self, forKey: .summary)
            summaryOverride = try container.decodeIfPresent(String.self, forKey: .summaryOverride)
            backgroundColor = try container.decodeIfPresent(String.self, forKey: .backgroundColor)
            primary = try container.decodeIfPresent(Bool.self, forKey: .primary) ?? false
            deleted = try container.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
        }
    }

    struct EventListResponse: Decodable {
        let items: [EventItem]
        let nextPageToken: String?
    }

    struct EventItem: Decodable {
        struct EventDateTime: Decodable {
            let date: String?
            let dateTime: String?
            let timeZone: String?

            init(date: String?, dateTime: String?, timeZone: String? = nil) {
                self.date = date
                self.dateTime = dateTime
                self.timeZone = timeZone
            }

            func resolvedDate(calendar: Calendar) throws -> Date? {
                if let dateTime {
                    if let parsed = Self.googleCalendarWithFractionalSeconds.date(from: dateTime) {
                        return parsed
                    }
                    if let parsed = Self.googleCalendar.date(from: dateTime) {
                        return parsed
                    }
                    return localDate(from: dateTime)
                }

                if let date {
                    return try calendar.googleCalendarDate(from: date)
                }

                return nil
            }

            func resolvedRecurrenceId(calendar: Calendar) throws -> String? {
                if let date {
                    _ = try calendar.googleCalendarDate(from: date)
                    guard let recurrenceId = ICalendarRecurrenceID.date(date) else {
                        throw GoogleCalendarAPIError.invalidCalendarDate(date)
                    }
                    return recurrenceId
                }

                guard let resolvedDate = try resolvedDate(calendar: calendar) else {
                    throw GoogleCalendarAPIError.invalidCalendarDate(dateTime ?? "")
                }
                return ICalendarRecurrenceID.dateTime(resolvedDate)
            }

            private func localDate(from value: String) -> Date? {
                guard let timeZone = timeZone.flatMap(TimeZone.init(identifier:)) else { return nil }
                for includesFractionalSeconds in [true, false] {
                    let formatter = ISO8601DateFormatter()
                    formatter.timeZone = timeZone
                    formatter.formatOptions = includesFractionalSeconds
                        ? [.withFullDate, .withTime, .withColonSeparatorInTime, .withFractionalSeconds]
                        : [.withFullDate, .withTime, .withColonSeparatorInTime]
                    if let date = formatter.date(from: value) {
                        return date
                    }
                }
                return nil
            }

            private nonisolated(unsafe) static let googleCalendarWithFractionalSeconds: ISO8601DateFormatter = {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                return formatter
            }()

            private nonisolated(unsafe) static let googleCalendar: ISO8601DateFormatter = {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime]
                return formatter
            }()
        }

        struct ConferenceData: Decodable {
            struct EntryPoint: Decodable {
                let uri: String?
                let entryPointType: String?

                init(uri: String?, entryPointType: String? = nil) {
                    self.uri = uri
                    self.entryPointType = entryPointType
                }
            }

            let entryPoints: [EntryPoint]
        }

        let id: String
        let summary: String?
        let description: String?
        let location: String?
        let iCalUID: String?
        let htmlLink: String?
        let hangoutLink: String?
        let start: EventDateTime
        let end: EventDateTime
        let originalStartTime: EventDateTime?
        let recurringEventId: String?
        let conferenceData: ConferenceData?
        let eventType: String?
        let transparency: String?
        let attendees: [GoogleCalendarAttendee]?
        let organizer: GoogleCalendarAttendee?

        init(
            id: String,
            summary: String?,
            description: String?,
            location: String? = nil,
            iCalUID: String?,
            htmlLink: String?,
            hangoutLink: String?,
            start: EventDateTime,
            end: EventDateTime,
            originalStartTime: EventDateTime?,
            recurringEventId: String? = nil,
            conferenceData: ConferenceData?,
            eventType: String?,
            transparency: String? = nil,
            attendees: [GoogleCalendarAttendee]? = nil,
            organizer: GoogleCalendarAttendee? = nil
        ) {
            self.id = id
            self.summary = summary
            self.description = description
            self.location = location
            self.iCalUID = iCalUID
            self.htmlLink = htmlLink
            self.hangoutLink = hangoutLink
            self.start = start
            self.end = end
            self.originalStartTime = originalStartTime
            self.recurringEventId = recurringEventId
            self.conferenceData = conferenceData
            self.eventType = eventType
            self.transparency = transparency
            self.attendees = attendees
            self.organizer = organizer
        }

        var hasOtherAttendees: Bool {
            attendees?.contains { !$0.isCurrentUser } == true
        }

        var isDeclinedByCurrentUser: Bool {
            attendees?.first(where: \.isCurrentUser)?.responseStatus == "declined"
        }

        var isCurrentUserAttending: Bool {
            attendees?.isEmpty != false
                || organizer?.isCurrentUser == true
                || attendees?.first(where: \.isCurrentUser)?.responseStatus == "accepted"
        }

        var calendarParticipants: [CalendarParticipant] {
            var participants = (attendees ?? []).map { $0.calendarParticipant() }
            if let organizer {
                participants.insert(organizer.calendarParticipant(), at: 0)
            }
            return participants
        }
    }
}

private extension URL {
    var isHTTPS: Bool {
        scheme?.lowercased() == "https"
    }
}

private extension Calendar {
    func googleCalendarDate(from value: String) throws -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.calendar = self
        formatter.timeZone = timeZone
        guard let date = formatter.date(from: value) else {
            throw GoogleCalendarAPIError.invalidCalendarDate(value)
        }
        return date
    }
}

private extension CharacterSet {
    static let calendarAPIPathComponentAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
}
