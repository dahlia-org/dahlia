import SwiftUI

package struct CalendarEventPopoverContent: View {
    // Keep the popover's root size stable while presented. Content-driven window resizing can re-enter AppKit's display cycle.
    private static let contentWidth = 360.0
    private static let heightWithDescription = 280.0
    private static let heightWithoutDescription = 120.0

    package let title: String
    package let dateText: String
    package let attributedDescription: AttributedString?

    package var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: "calendar")
                    .font(.dahliaHeadline)

                Text(dateText)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)

                if let attributedDescription {
                    Divider()

                    Text(attributedDescription)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: Self.contentWidth, height: contentHeight, alignment: .topLeading)
        .padding()
    }

    private var contentHeight: Double {
        attributedDescription == nil ? Self.heightWithoutDescription : Self.heightWithDescription
    }

}
