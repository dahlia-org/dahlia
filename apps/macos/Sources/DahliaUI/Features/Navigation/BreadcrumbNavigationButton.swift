import SwiftUI

package struct BreadcrumbNavigationButton: View {
    package let title: String
    package let systemImage: String
    package var hasExportFolder = false
    package let action: () -> Void

    @Environment(BreadcrumbHoverSession.self) private var hoverSession

    package var body: some View {
        MainSidebarAccountMenuRow(title: title, image: Image(systemName: systemImage), hasExportFolder: hasExportFolder) {
            hoverSession.dismissAll()
            action()
        }
    }

}
