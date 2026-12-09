import DahliaFoundation
import SwiftUI

package struct CheckForUpdatesView: View {
    package let controller: any AppUpdating

    package var body: some View {
        Button(L10n.checkForUpdates, action: controller.checkForUpdates)
            .disabled(!controller.canCheckForUpdates)
    }

    package init(controller: any AppUpdating) { self.controller = controller }
}
