import SwiftUI

package struct MainSidebarAccountMenuPanel<Content: View>: View {
    package let width: CGFloat
    @ViewBuilder let content: Content

    package var body: some View {
        content
            .padding(6)
            .frame(width: width)
            .background(
                Color(nsColor: .windowBackgroundColor),
                in: .rect(cornerRadius: DahliaDesign.Card.regularCornerRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: DahliaDesign.Card.regularCornerRadius)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5)
            }
            .containerShape(.rect(cornerRadius: DahliaDesign.Card.regularCornerRadius))
    }

    package init(width: CGFloat, @ViewBuilder content: @escaping () -> Content) {
        self.width = width
        self.content = content()
    }
}
