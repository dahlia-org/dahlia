import DahliaDomain
import SwiftUI

package struct ChatMeetingReferenceDetailView: View {
    package let name: String
    package let reference: ChatMeetingReference?

    package var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "calendar")
                .dahliaFixedSymbol()
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .bold()
                    .lineLimit(2)
                if let reference {
                    Text(reference.recordingStartedAt, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                }
            }
        }
        .padding(12)
        .frame(minWidth: 220, maxWidth: 320, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

}
