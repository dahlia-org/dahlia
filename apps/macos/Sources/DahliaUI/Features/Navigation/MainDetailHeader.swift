import SwiftUI

package struct MainDetailHeader<NavigationContent: View>: View {
    package var reservesChatControl = true
    package let leadingInset: CGFloat
    @ViewBuilder let navigationContent: NavigationContent

    package var body: some View {
        DahliaWindowHeader {
            navigationContent
            if reservesChatControl {
                Color.clear
                    .frame(width: DahliaDesign.windowHeaderControlSize)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, leadingInset)
    }

    package init(reservesChatControl: Bool = true, leadingInset: CGFloat, @ViewBuilder navigationContent: @escaping () -> NavigationContent) {
        self.reservesChatControl = reservesChatControl
        self.leadingInset = leadingInset
        self.navigationContent = navigationContent()
    }
}
