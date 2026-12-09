import DahliaFoundation
import SwiftUI

package struct MainSidebarUpdateBadge: View {
    package var updateController: any AppUpdating

    @State private var isHovered = false

    package var body: some View {
        Button(L10n.update, action: updateController.showUpdateDialog)
            .font(.dahliaSecondary.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .foregroundStyle(.white)
            .background(backgroundColor, in: Capsule())
            .contentShape(Capsule())
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(helpText)
    }

    private var backgroundColor: Color {
        isHovered ? Color.accentColor.opacity(0.85) : Color.accentColor
    }

    private var helpText: String {
        guard let version = updateController.availableVersion else {
            return L10n.updateAvailable
        }
        return L10n.updateAvailableVersion(version)
    }
}
