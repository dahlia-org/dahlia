import DahliaFoundation
import SwiftUI

package struct ChatConfigurationRow: View {
    package let title: String
    package let isSelected: Bool
    package var isEnabled = true
    package var leadingSystemImage: String?
    package var trailingSystemImage: String?
    package let action: () -> Void

    @State private var isHovering = false

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let leadingSystemImage {
                    Image(systemName: leadingSystemImage)
                        .dahliaFixedSymbol()
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                }

                Text(title)
                    .font(.dahliaBody)
                    .foregroundStyle(isEnabled ? DahliaDesign.primaryTextColor : DahliaDesign.optionalTextColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                if isSelected || trailingSystemImage != nil {
                    Image(systemName: trailingSystemImage ?? "checkmark")
                        .dahliaFixedSymbol()
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: ChatDesign.configurationRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .background(
            isHovering && isEnabled || isSelected ? DahliaDesign.contentHighlightColor : .clear,
            in: .rect(corners: .concentric(
                minimum: .fixed(DahliaDesign.Highlight.regularCornerRadius)
            ))
        )
        .onHover { isHovering = $0 }
        .accessibilityValue(isSelected ? L10n.selected : "")
    }

    package init(
        title: String,
        isSelected: Bool,
        isEnabled: Bool = true,
        leadingSystemImage: String? = nil,
        trailingSystemImage: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.leadingSystemImage = leadingSystemImage
        self.trailingSystemImage = trailingSystemImage
        self.action = action
    }
}
