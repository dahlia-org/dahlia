import SwiftUI

package struct MainSidebarAccountMenuRow: View {
    package let title: String
    package var subtitle: String?
    package var image: Image?
    package var hasExportFolder = false
    package var imageColor: Color?
    package var showsDisclosure = false
    package var selectionState: Bool?
    package var isEnabled = true
    package var isKeyboardHighlighted = false
    package var help: String?
    package var showsHelp = true
    package var onHoverStart: (() -> Void)?
    package var onHoverStartAtY: ((CGFloat) -> Void)?
    package var onHoverEnd: (() -> Void)?
    package let action: () -> Void

    @State private var isHovered = false
    @State private var minY: CGFloat = 0

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let image {
                    image
                        .resizable()
                        .foregroundStyle(imageColor ?? DahliaDesign.sidebarPrimaryTextColor)
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                        .frame(width: 18)
                        .workspaceExportFolderBadge(isVisible: hasExportFolder)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 12)

                if showsDisclosure {
                    Image(systemName: "chevron.right")
                        .font(.dahliaSecondary)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .accessibilityHidden(true)
                } else if let selectionState {
                    Image(systemName: "checkmark")
                        .dahliaFixedSymbol()
                        .foregroundStyle(.tint)
                        .opacity(selectionState ? 1 : 0)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .contentShape(.rect(corners: .concentric(
                minimum: .fixed(DahliaDesign.Highlight.compactCornerRadius)
            )))
            .background(
                (isHovered || isKeyboardHighlighted) && isEnabled ? DahliaDesign.sidebarHighlightColor : .clear,
                in: .rect(corners: .concentric(
                    minimum: .fixed(DahliaDesign.Highlight.compactCornerRadius)
                ))
            )
            .font(.dahliaBody.bold())
            .foregroundStyle(DahliaDesign.sidebarPrimaryTextColor)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .help(showsHelp ? (help ?? title) : "")
        .accessibilityHint(help ?? "")
        .accessibilityAddTraits(selectionState == true ? .isSelected : [])
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).minY
        } action: {
            minY = $0
        }
        .onHover { hovered in
            isHovered = hovered
            if hovered {
                onHoverStart?()
                onHoverStartAtY?(minY)
            } else {
                onHoverEnd?()
            }
        }
    }

    package init(
        title: String,
        subtitle: String? = nil,
        image: Image? = nil,
        hasExportFolder: Bool = false,
        imageColor: Color? = nil,
        showsDisclosure: Bool = false,
        selectionState: Bool? = nil,
        isEnabled: Bool = true,
        isKeyboardHighlighted: Bool = false,
        help: String? = nil,
        showsHelp: Bool = true,
        onHoverStart: (() -> Void)? = nil,
        onHoverStartAtY: ((CGFloat) -> Void)? = nil,
        onHoverEnd: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.image = image
        self.hasExportFolder = hasExportFolder
        self.imageColor = imageColor
        self.showsDisclosure = showsDisclosure
        self.selectionState = selectionState
        self.isEnabled = isEnabled
        self.isKeyboardHighlighted = isKeyboardHighlighted
        self.help = help
        self.showsHelp = showsHelp
        self.onHoverStart = onHoverStart
        self.onHoverStartAtY = onHoverStartAtY
        self.onHoverEnd = onHoverEnd
        self.action = action
    }
}
