import SwiftUI

package extension View {
    func chatPanelStyle() -> some View {
        background(.background, in: RoundedRectangle(cornerRadius: ChatDesign.panelCornerRadius))
            .clipShape(RoundedRectangle(cornerRadius: ChatDesign.panelCornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: ChatDesign.panelCornerRadius)
                    .stroke(.separator.opacity(0.65), lineWidth: 1)
            }
            .containerShape(.rect(cornerRadius: ChatDesign.panelCornerRadius))
            .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
            .accessibilityElement(children: .contain)
    }
}
