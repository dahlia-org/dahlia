import DahliaDomain
import SwiftUI

package struct ChatMeetingPickerRow: View {
    package let reference: ChatMeetingReference
    package let isHighlighted: Bool

    package var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isHighlighted ? "chevron.right" : "calendar")
                .dahliaFixedSymbol()
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(reference.name)
                    .lineLimit(1)
                Text(reference.recordingStartedAt, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isHighlighted ? Color.accentColor.opacity(0.14) : .clear,
            in: .rect(corners: .concentric(
                minimum: .fixed(DahliaDesign.Highlight.regularCornerRadius)
            ))
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

}
