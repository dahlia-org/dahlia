import SwiftUI

struct CalendarEventSidebarHoverCard: View {
    static let descriptionLineLimit = 8

    let event: CalendarEvent

    @State private var descriptionText = ""
    @State private var cardWidth = DahliaDesign.sidebarHoverCardWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(event.resolvedMeetingTitle)
                    .bold()
                    .lineLimit(2)

                Spacer(minLength: 0)

                Text(durationText)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .fixedSize()
            }

            Label(CalendarEventMenuContent.detailTimeText(for: event), systemImage: "calendar")

            if let conferenceURI = event.conferenceURI {
                Label {
                    Text(MeetingLinkService(conferenceURL: conferenceURI)?.displayName ?? conferenceURI.host() ?? L10n.join)
                } icon: {
                    MeetingLinkServiceLogo(conferenceURL: conferenceURI)
                }
            }

            if let location = event.location?.nilIfBlank, !location.hasPrefix("http") {
                Label(location, systemImage: "mappin.and.ellipse")
            }

            ForEach(event.meetingRoomNames, id: \.self) { roomName in
                Label(roomName, systemImage: "door.left.hand.closed")
            }

            if let descriptionText = descriptionText.nilIfBlank {
                Text(descriptionText)
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .lineLimit(Self.descriptionLineLimit)
            }
        }
        .lineLimit(1)
        .dahliaSidebarHoverCard(width: cardWidth)
        .accessibilityElement(children: .combine)
        .onChange(of: event.description, initial: true) { _, description in
            descriptionText = Self.plainDescription(from: description)
            cardWidth = Self.cardWidth(for: descriptionText)
        }
    }

    /// Google descriptions are often HTML. Keep their line breaks and paragraph gaps, but collapse runs of blank lines into
    /// one so they do not use up the line limit.
    static func plainDescription(from description: String) -> String {
        guard let description = description.nilIfBlank else { return "" }
        // Plain text drops AppKit's paragraph margins, so make those gaps explicit before importing HTML.
        let source = description.replacingOccurrences(
            of: #"</p\s*>"#,
            with: "</p><br>",
            options: [.regularExpression, .caseInsensitive]
        )
        let lines = CalendarEventDescriptionFormatter.plainString(from: source)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.indices
            .filter { !lines[$0].isEmpty || ($0 > 0 && !lines[$0 - 1].isEmpty) }
            .map { lines[$0] }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Widens the card for a long description, up to about 40 full-width characters per line.
    static func cardWidth(for description: String) -> CGFloat {
        let font = NSFont.dahliaSecondary
        let padding: CGFloat = 24
        let widestLine = description.components(separatedBy: .newlines)
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        return min(max(DahliaDesign.sidebarHoverCardWidth, ceil(widestLine) + padding), font.pointSize * 40 + padding)
    }

    private var durationText: String {
        if event.isAllDay { return L10n.calendarAllDay }
        let wholeMinutes = Int(max(0, event.endDate.timeIntervalSince(event.startDate))) / 60
        return Duration.seconds(wholeMinutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }
}

/// The brand icon of the service that hosts a meeting link; other links show a video symbol.
struct MeetingLinkServiceLogo: View {
    let conferenceURL: URL

    var body: some View {
        if let resource = MeetingLinkService(conferenceURL: conferenceURL)?.logoResource,
           let image = Bundle.appModule.image(forResource: resource) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
        } else {
            Image(systemName: "video")
        }
    }
}

private extension MeetingLinkService {
    var logoResource: String {
        switch self {
        case .googleMeet: "MeetingServiceGoogleMeet"
        case .zoom: "MeetingServiceZoom"
        case .teams: "MeetingServiceTeams"
        case .slack: "IntegrationSlack"
        }
    }
}
