import SwiftUI

package struct SidebarSectionHeader: View {
    package let title: String

    package var body: some View {
        Text(title)
            .font(.dahliaSectionHeader)
            .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

}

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
