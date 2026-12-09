import DahliaCalendar
import DahliaFoundation
import SwiftUI

package struct CalendarEventSidebarHoverCard: View {
    package static let descriptionLineLimit = 8

    package let event: CalendarEvent

    @State private var descriptionText = ""
    @State private var cardWidth = DahliaDesign.sidebarHoverCardWidth
    @State private var previewWorker = CalendarEventHoverPreviewWorker()

    package var body: some View {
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
        .task(id: event.description) {
            descriptionText = ""
            cardWidth = DahliaDesign.sidebarHoverCardWidth
            let description = await previewWorker.description(from: event.description)
            guard !Task.isCancelled else { return }
            descriptionText = description
            cardWidth = Self.cardWidth(for: description)
        }
    }

    /// Widens the card for a long description, up to about 40 full-width characters per line.
    package static func cardWidth(for description: String) -> CGFloat {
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
package struct MeetingLinkServiceLogo: View {
    @Environment(\.resourceLocator) private var resources
    package let conferenceURL: URL

    package var body: some View {
        if let resource = MeetingLinkService(conferenceURL: conferenceURL)?.logoResource,
           let image = resources.image(forResource: resource) {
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
