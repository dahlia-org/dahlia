import Foundation

package enum CalendarEventPlatform {
    package static let googleCalendar = "GoogleCalendar"
    package static let macOSCalendar = "MacOSCalendar"
}

package struct CalendarEvent: Identifiable, Equatable, Codable, Sendable {
    package enum ResponseStatus: String, Codable, Sendable {
        case pending, tentative, accepted, declined, unknown

        package init(google value: String?) {
            self = switch value {
            case "needsAction": .pending
            case "tentative": .tentative
            case "accepted": .accepted
            case "declined": .declined
            default: .unknown
            }
        }
    }

    package let id: String
    package var providerID: String?
    package let calendarID: String
    package let calendarName: String
    package let calendarColorHex: String?
    package let platform: String
    package let platformId: String
    package let title: String
    package let description: String
    package let icalUid: String?
    package let recurrenceId: String
    package let startDate: Date
    package let endDate: Date
    package let isAllDay: Bool
    package let isFree: Bool
    package let hasOtherAttendees: Bool
    package let isDeclined: Bool
    package let isAttending: Bool
    package let responseStatus: ResponseStatus
    package let isOutOfOffice: Bool
    package let participants: [CalendarParticipant]
    package let location: String?
    package let conferenceURI: URL?
    package let url: URL?

    package init(
        id: String,
        calendarID: String,
        calendarName: String,
        calendarColorHex: String?,
        platform: String = CalendarEventPlatform.googleCalendar,
        platformId: String,
        title: String,
        description: String,
        icalUid: String?,
        recurrenceId: String = ICalendarRecurrenceID.singleEvent,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool,
        isFree: Bool = false,
        hasOtherAttendees: Bool = false,
        isDeclined: Bool = false,
        isAttending: Bool = false,
        responseStatus: ResponseStatus = .unknown,
        isOutOfOffice: Bool = false,
        participants: [CalendarParticipant] = [],
        location: String? = nil,
        conferenceURI: URL?,
        url: URL? = nil
    ) {
        self.id = id
        self.calendarID = calendarID
        self.calendarName = calendarName
        self.calendarColorHex = calendarColorHex
        self.platform = platform
        self.platformId = platformId
        self.title = title
        self.description = description
        self.icalUid = icalUid
        self.recurrenceId = recurrenceId
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.isFree = isFree
        self.hasOtherAttendees = hasOtherAttendees
        self.isDeclined = isDeclined
        self.isAttending = isAttending && !isDeclined
        self.responseStatus = responseStatus == .unknown ? (isDeclined ? .declined : isAttending ? .accepted : .unknown) : responseStatus
        self.isOutOfOffice = isOutOfOffice || Self.titleIndicatesOutOfOffice(title)
        self.participants = participants
        self.location = location?.nilIfBlank
        self.conferenceURI = conferenceURI
        self.url = url
    }
}

package extension CalendarEvent {
    func scoped(to providerID: String) -> CalendarEvent {
        var event = self
        event.providerID = providerID
        return event
    }

    /// UI identity includes the registration; physical meeting identity remains the iCalendar key.
    var displayID: String { providerID.map { "\($0)::\(id)" } ?? id }

    var key: CalendarEventKey? {
        CalendarEventKey(icalUid: icalUid, recurrenceId: recurrenceId)
    }

    var resolvedMeetingTitle: String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedTitle.isEmpty ? L10n.newMeeting : trimmedTitle
    }

    /// 場所欄に既に含まれている会議室は重複表示しない。メールアドレスのない会議室は統合されずに残るため、名前でも重複を除く。
    var meetingRoomNames: [String] {
        var seenNames: Set<String> = []
        return participants
            .filter { $0.kind == .room || $0.kind == .resource }
            .compactMap { CalendarAttendeeNormalizer.displayName($0.displayName) }
            .filter { location?.localizedCaseInsensitiveContains($0) != true }
            .filter { seenNames.insert($0).inserted }
    }

    static func titleIndicatesOutOfOffice(_ title: String) -> Bool {
        title
            .uppercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .contains { $0 == "OOO" || $0 == "OOTO" }
    }
}

package extension [CalendarEvent] {
    /// 接続や OS をまたぐ同じ物理イベントは UID と RECURRENCE-ID で 1 件へまとめ、Google の情報を優先する。
    /// 同じ接続内の複数カレンダーにある予定は残す。
    func deduplicatedAcrossSources(mergingMissingMetadata: Bool = true) -> [CalendarEvent] {
        var indexByKey: [CalendarEventKey: Int] = [:]
        var result: [CalendarEvent] = []

        for event in self {
            guard let key = event.key else {
                result.append(event)
                continue
            }

            guard let existingIndex = indexByKey[key] else {
                indexByKey[key] = result.count
                result.append(event)
                continue
            }

            let existing = result[existingIndex]
            if existing.platform == event.platform, existing.providerID == event.providerID {
                result.append(event)
            } else {
                let preferred = event.platform == CalendarEventPlatform.googleCalendar ? event : existing
                let fallback = event.platform == CalendarEventPlatform.googleCalendar ? existing : event
                result[existingIndex] = mergingMissingMetadata
                    ? preferred.mergingMissingMetadata(from: fallback)
                    : preferred
            }
        }
        return result
    }
}

private extension CalendarEvent {
    func mergingMissingMetadata(from fallback: CalendarEvent) -> CalendarEvent {
        let differentRegistrations = providerID != nil && fallback.providerID != nil && providerID != fallback.providerID
        var event = CalendarEvent(
            id: id,
            calendarID: calendarID,
            calendarName: calendarName,
            calendarColorHex: calendarColorHex,
            platform: platform,
            platformId: platformId,
            title: title,
            description: description.nilIfBlank ?? fallback.description,
            icalUid: icalUid,
            recurrenceId: recurrenceId,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            isFree: isFree,
            hasOtherAttendees: hasOtherAttendees || fallback.hasOtherAttendees,
            isDeclined: differentRegistrations ? isDeclined && fallback.isDeclined : isDeclined || fallback.isDeclined,
            isAttending: isAttending || fallback.isAttending,
            responseStatus: responseStatus == .unknown && !differentRegistrations ? fallback.responseStatus : responseStatus,
            isOutOfOffice: isOutOfOffice || fallback.isOutOfOffice,
            participants: mergedParticipants(with: fallback.participants),
            location: location ?? fallback.location,
            conferenceURI: conferenceURI ?? fallback.conferenceURI,
            url: url ?? fallback.url
        )
        event.providerID = providerID
        return event
    }

    func mergedParticipants(with fallbackParticipants: [CalendarParticipant]) -> [CalendarParticipant] {
        var result: [CalendarParticipant] = []
        var indexByEmail: [String: Int] = [:]

        for participant in participants + fallbackParticipants {
            guard let email = participant.email.flatMap(CalendarAttendeeNormalizer.email) else {
                result.append(participant)
                continue
            }
            guard let existingIndex = indexByEmail[email] else {
                indexByEmail[email] = result.count
                result.append(participant)
                continue
            }
            result[existingIndex] = result[existingIndex].mergingMissingMetadata(from: participant)
        }
        return result
    }
}

extension CalendarEvent {
    private enum CodingKeys: String, CodingKey {
        case id
        case providerID
        case calendarID
        case calendarName
        case calendarColorHex
        case platform
        case platformId
        case title
        case description
        case icalUid
        case recurrenceId
        case startDate
        case endDate
        case isAllDay
        case isFree
        case hasOtherAttendees
        case isDeclined
        case isAttending
        case responseStatus
        case isOutOfOffice
        case participants
        case location
        case conferenceURI
        case url
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case meetingURL
        case sourceEventURL
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID)
        calendarID = try container.decode(String.self, forKey: .calendarID)
        calendarName = try container.decode(String.self, forKey: .calendarName)
        calendarColorHex = try container.decodeIfPresent(String.self, forKey: .calendarColorHex)
        platform = try container.decode(String.self, forKey: .platform)
        platformId = try container.decode(String.self, forKey: .platformId)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decode(String.self, forKey: .description)
        icalUid = try container.decodeIfPresent(String.self, forKey: .icalUid)
        recurrenceId = try container.decodeIfPresent(String.self, forKey: .recurrenceId) ?? ICalendarRecurrenceID.singleEvent
        startDate = try container.decode(Date.self, forKey: .startDate)
        endDate = try container.decode(Date.self, forKey: .endDate)
        isAllDay = try container.decode(Bool.self, forKey: .isAllDay)
        isFree = try container.decodeIfPresent(Bool.self, forKey: .isFree) ?? false
        hasOtherAttendees = try container.decodeIfPresent(Bool.self, forKey: .hasOtherAttendees) ?? false
        isDeclined = try container.decodeIfPresent(Bool.self, forKey: .isDeclined) ?? false
        let decodedIsAttending = try container.decodeIfPresent(Bool.self, forKey: .isAttending) ?? false
        isAttending = decodedIsAttending && !isDeclined
        responseStatus = try container.decodeIfPresent(ResponseStatus.self, forKey: .responseStatus)
            ?? (isDeclined ? .declined : isAttending ? .accepted : .unknown)
        let decodedIsOutOfOffice = try container.decodeIfPresent(Bool.self, forKey: .isOutOfOffice) ?? false
        isOutOfOffice = decodedIsOutOfOffice || Self.titleIndicatesOutOfOffice(title)
        participants = try container.decodeIfPresent([CalendarParticipant].self, forKey: .participants) ?? []
        location = try container.decodeIfPresent(String.self, forKey: .location)
        conferenceURI = try container.decodeIfPresent(URL.self, forKey: .conferenceURI)
            ?? legacyContainer.decodeIfPresent(URL.self, forKey: .meetingURL)
        url = try container.decodeIfPresent(URL.self, forKey: .url)
            ?? legacyContainer.decodeIfPresent(URL.self, forKey: .sourceEventURL)
    }
}
