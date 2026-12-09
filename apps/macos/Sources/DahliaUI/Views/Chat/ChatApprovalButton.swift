import SwiftUI

package struct ChatApprovalButton: View {
    package enum Prominence {
        case primary
        case secondary
    }

    package let title: String
    package var helpText: String?
    package let prominence: Prominence
    package let isEnabled: Bool
    package let action: () -> Void

    @State private var isHovering = false
    @State private var isHelpPresented = false

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if let helpText {
                    Image(systemName: "info.circle")
                        .dahliaFixedSymbol()
                        .imageScale(.small)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .onHover(perform: showHelpOnHover)
                        .popover(isPresented: $isHelpPresented, arrowEdge: .bottom) {
                            Text(helpText)
                                .font(.dahliaBody)
                                .padding(12)
                        }
                        .accessibilityLabel(helpText)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .foregroundStyle(
                prominence == .primary ? AnyShapeStyle(.white) : AnyShapeStyle(DahliaDesign.primaryTextColor)
            )
            .background(backgroundStyle, in: Capsule())
            .overlay {
                if prominence == .secondary {
                    Capsule()
                        .stroke(.secondary.opacity(0.25), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.6)
        .onHover { isHovering = $0 }
        .accessibilityInputLabels([title])
    }

    private var backgroundStyle: AnyShapeStyle {
        switch prominence {
        case .primary:
            if isHovering {
                AnyShapeStyle(.primary.opacity(0.72))
            } else {
                AnyShapeStyle(.primary.opacity(0.85))
            }
        case .secondary:
            if isHovering {
                AnyShapeStyle(DahliaDesign.contentHighlightColor)
            } else {
                AnyShapeStyle(.background)
            }
        }
    }

    private func showHelpOnHover(_ isHovering: Bool) {
        isHelpPresented = isHovering
    }

}
