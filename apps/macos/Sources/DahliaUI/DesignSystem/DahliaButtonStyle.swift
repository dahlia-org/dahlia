import SwiftUI

package enum DahliaButtonVariant {
    case primary
    case secondary
    case destructive
    /// No border or fill until hovered, for icon-only buttons.
    case borderless
}

package struct DahliaButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dahliaColorTheme) private var theme
    @State private var isHovered = false

    package let variant: DahliaButtonVariant
    package let cornerRadius: CGFloat

    package func makeBody(configuration: Configuration) -> some View {
        // A destructive role on the default style reads as destructive, as it does on native buttons.
        let variant = variant == .secondary && configuration.role == .destructive ? .destructive : variant
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(foregroundColor(variant))
            .background(
                backgroundColor(variant, isPressed: configuration.isPressed),
                in: .rect(cornerRadius: cornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(borderColor(variant), lineWidth: 1)
            }
            .contentShape(.rect(cornerRadius: cornerRadius))
            .opacity(isEnabled ? 1 : 0.45)
            // Set by hand, as the split views' dividers do: inside a `List` (the sidebar's), `pointerStyle` is overridden.
            .onContinuousHover { phase in
                isHovered = phase != .ended
                (isHovered && isEnabled ? NSCursor.pointingHand : NSCursor.arrow).set()
            }
    }

    private func foregroundColor(_ variant: DahliaButtonVariant) -> Color {
        switch variant {
        case .primary:
            DahliaDesign.primaryButtonForegroundColor(theme)
        case .secondary, .borderless:
            DahliaDesign.primaryTextColor
        case .destructive:
            .red
        }
    }

    private func backgroundColor(_ variant: DahliaButtonVariant, isPressed: Bool) -> Color {
        switch variant {
        case .primary:
            DahliaDesign.primaryButtonBackgroundColor(for: interactionState(isPressed: isPressed), theme: theme)
        case .secondary:
            DahliaDesign.secondaryButtonBackgroundColor(for: interactionState(isPressed: isPressed))
        case .destructive:
            Color.primary.opacity(isPressed ? 0.14 : isHovered ? 0.10 : 0.06)
        case .borderless:
            Color.primary.opacity(isPressed ? 0.14 : isHovered ? 0.08 : 0)
        }
    }

    private func interactionState(isPressed: Bool) -> DahliaDesign.Button.InteractionState {
        if isPressed { return .pressed }
        if isHovered { return .hovered }
        return .normal
    }

    private func borderColor(_ variant: DahliaButtonVariant) -> Color {
        switch variant {
        case .primary, .borderless:
            .clear
        case .secondary:
            Color.primary.opacity(0.15)
        case .destructive:
            Color.red.opacity(0.18)
        }
    }

}

package extension ButtonStyle where Self == DahliaButtonStyle {
    static func dahlia(
        _ variant: DahliaButtonVariant = .secondary,
        cornerRadius: CGFloat = DahliaDesign.Button.cornerRadius
    ) -> DahliaButtonStyle {
        DahliaButtonStyle(variant: variant, cornerRadius: cornerRadius)
    }
}
