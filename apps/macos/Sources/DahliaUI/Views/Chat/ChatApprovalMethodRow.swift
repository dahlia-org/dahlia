import DahliaFoundation
import SwiftUI

package struct ChatApprovalMethodRow: View {
    package let method: ChatApprovalMethod
    package let isSelected: Bool
    package let action: () -> Void

    @State private var isHovering = false

    package var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: method.systemImage)
                    .dahliaFixedSymbol()
                    .frame(width: 20)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(method.title)
                        .font(.dahliaBody)
                    Text(method.description)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.optionalTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .dahliaFixedSymbol()
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(DahliaDesign.primaryTextColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            isHovering || isSelected ? DahliaDesign.contentHighlightColor : .clear,
            in: .rect(corners: .concentric(
                minimum: .fixed(DahliaDesign.Highlight.regularCornerRadius)
            ))
        )
        .onHover { isHovering = $0 }
        .accessibilityValue(isSelected ? L10n.selected : "")
        .accessibilityHint(method.description)
    }

}
