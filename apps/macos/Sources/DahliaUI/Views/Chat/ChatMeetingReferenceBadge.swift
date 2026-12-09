import SwiftUI

package struct ChatMeetingReferenceBadge: View {
    package let name: String

    package var body: some View {
        Label(name, systemImage: "calendar")
            .font(.dahliaSecondary)
            .lineLimit(1)
            .frame(maxWidth: 240, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                .background.opacity(0.72),
                in: RoundedRectangle(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                    .stroke(.separator, lineWidth: 1)
            }
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
    }

}
