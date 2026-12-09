import SwiftUI

package struct SettingsSelectableRowHoverModifier: ViewModifier {
    package let isEnabled: Bool
    @State private var isHovered = false

    package func body(content: Content) -> some View {
        content
            .background(
                isEnabled && isHovered ? DahliaDesign.sidebarHighlightColor : .clear,
                in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
            )
            .onHover { isHovered = $0 }
    }

}
