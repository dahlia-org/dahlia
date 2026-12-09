import SwiftUI

package struct MainSidebarNavigationAccessoryButton: View {
    package let title: String
    package let systemImage: String
    package let isEnabled: Bool
    package let action: () -> Void

    @State private var isHovered = false

    package var body: some View {
        DahliaWindowHeaderIconButton(
            label: title,
            systemImage: systemImage,
            showsHoverHighlight: false,
            presentsHelpInContainerOverlay: true,
            action: action
        )
        .foregroundStyle(foregroundColor)
        .disabled(!isEnabled)
        .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        guard isEnabled else { return .secondary.opacity(0.35) }
        return isHovered ? .primary : .secondary.opacity(0.65)
    }

}
