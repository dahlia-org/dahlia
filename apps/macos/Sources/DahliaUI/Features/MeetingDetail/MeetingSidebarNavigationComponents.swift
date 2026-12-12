import SwiftUI

package struct SidebarNavigationRowModifier: ViewModifier {
    package var isSelected = false
    @State private var isHovered = false

    package func body(content: Content) -> some View {
        content
            .foregroundStyle(DahliaDesign.sidebarPrimaryTextColor)
            .dahliaSidebarHoverHighlight(isHovered: isHovered, isSelected: isSelected)
            .animation(.easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
    }

}
