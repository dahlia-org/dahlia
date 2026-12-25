import SwiftUI

package extension View {
    func mainSidebarBackground() -> some View {
        background {
            SidebarMaterialBackground()
                .overlay {
                    Rectangle().fill(.dahliaWindowBackground)
                        .opacity(MainSidebarLayout.tintOpacity)
                }
                .ignoresSafeArea()
        }
    }

    func mainSidebarPane(
        width: CGFloat,
        minimumWidth: CGFloat = MainSidebarLayout.minimumWidth,
        maximumWidth: CGFloat = MainSidebarLayout.maximumWidth,
        isVisible: Bool = true,
        widthSourceID: Int = 0,
        onWidthChange: @escaping (CGFloat) -> Void
    ) -> some View {
        frame(
            minWidth: isVisible ? minimumWidth : 0,
            idealWidth: isVisible ? width : 0,
            maxWidth: isVisible ? maximumWidth : 0
        )
        .mainSidebarBackground()
        .background {
            if isVisible {
                SplitViewWidthSyncView(
                    width: width,
                    onWidthChange: onWidthChange,
                    widthSourceID: widthSourceID
                )
            }
        }
    }
}
