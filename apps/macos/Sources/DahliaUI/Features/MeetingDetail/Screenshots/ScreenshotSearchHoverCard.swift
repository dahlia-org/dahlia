import DahliaDomain
import SwiftUI

package struct ScreenshotSearchHoverCard: View {
    package static let descriptionLineLimit = 4

    package let result: ScreenshotSearchResult
    package let imageState: ScreenshotImageLoadModel.State

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScreenshotSearchResultImage(imageState: imageState)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(.rect(cornerRadius: DahliaDesign.Media.cornerRadius))

            Text(result.meetingTitle)
                .bold()
                .lineLimit(2)

            Label(
                result.capturedAt.formatted(date: .abbreviated, time: .shortened),
                systemImage: "calendar"
            )

            Text(result.meetingDescription)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .lineLimit(Self.descriptionLineLimit)
        }
        .dahliaSidebarHoverCard(width: MainSearchDesign.screenshotHoverCardWidth)
        .accessibilityHidden(true)
    }

}
