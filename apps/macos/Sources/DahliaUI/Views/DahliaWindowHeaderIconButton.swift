import SwiftUI

package struct DahliaWindowHeaderIconButton: View {
    package let label: String
    package let systemImage: String
    package let helpShortcut: String?
    package let showsHoverHighlight: Bool
    package let presentsHelpInContainerOverlay: Bool
    package let controlSize: CGFloat
    package let symbolFont: Font
    package let action: () -> Void

    @Environment(DahliaWindowHeaderHelpTimeline.self) private var helpTimeline: DahliaWindowHeaderHelpTimeline?
    @Environment(DahliaWindowHeaderHelpController.self) private var helpController
    @State private var helpID = UUID()
    @State private var helpSize: CGSize = .zero
    @State private var buttonMidX: CGFloat = 0
    @State private var buttonFrame: CGRect = .zero
    @State private var isHovering = false

    package init(
        label: String,
        systemImage: String,
        helpShortcut: String? = nil,
        showsHoverHighlight: Bool = true,
        presentsHelpInContainerOverlay: Bool = false,
        controlSize: CGFloat = DahliaDesign.windowHeaderControlSize,
        symbolFont: Font = .dahliaBody,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.systemImage = systemImage
        self.helpShortcut = helpShortcut
        self.showsHoverHighlight = showsHoverHighlight
        self.presentsHelpInContainerOverlay = presentsHelpInContainerOverlay
        self.controlSize = controlSize
        self.symbolFont = symbolFont
        self.action = action
    }

    package var body: some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(symbolFont)
                .frame(
                    width: controlSize,
                    height: controlSize
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(
            isHovering && showsHoverHighlight ? DahliaDesign.contentHighlightColor : .clear,
            in: .rect(cornerRadius: DahliaDesign.Highlight.regularCornerRadius)
        )
        .overlay {
            if !presentsHelpInContainerOverlay,
               helpController.visibleHelpID == helpID {
                DahliaWindowHeaderHelp(label: label, shortcut: helpShortcut)
                    .onGeometryChange(for: CGSize.self) { geometry in
                        geometry.size
                    } action: { size in
                        helpSize = size
                    }
                    .offset(x: helpHorizontalOffset, y: helpVerticalOffset)
                    .opacity(helpSize != .zero ? 1 : 0)
            }
        }
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.frame(in: .named(DahliaWindowHeaderHelpLayout.coordinateSpaceName)).midX
        } action: { midX in
            buttonMidX = midX
        }
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .global)
        } action: { frame in
            buttonFrame = frame
        }
        .onHover(perform: updateHoverState)
        .onDisappear { helpController.hoverEnded(for: helpID) }
        .zIndex(helpController.visibleHelpID == helpID ? 1 : 0)
        .accessibilityLabel(label)
    }

    private func updateHoverState(_ isHovering: Bool) {
        self.isHovering = isHovering
        if isHovering {
            helpController.hoverBegan(
                timeline: helpTimeline,
                for: helpID,
                label: label,
                shortcut: helpShortcut,
                buttonFrame: buttonFrame
            )
        } else {
            helpController.hoverEnded(for: helpID)
        }
    }

    private var helpHorizontalOffset: CGFloat {
        DahliaWindowHeaderHelpLayout.horizontalOffset(
            buttonMidX: buttonMidX,
            helpWidth: helpSize.width,
            windowBounds: helpController.windowBounds
        )
    }

    private var helpVerticalOffset: CGFloat {
        DahliaWindowHeaderHelpLayout.verticalOffset(
            buttonMinY: buttonFrame.minY,
            helpHeight: helpSize.height
        )
    }
}
