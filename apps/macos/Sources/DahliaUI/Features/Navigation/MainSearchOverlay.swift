import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MainSearchOverlay: View {
    @Bindable var model: MainSearchModel
    package var sidebarViewModel: SidebarViewModel
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let onOpenMeeting: (UUID) -> Void
    package let onOpenScreenshot: (ScreenshotSearchResult) -> Void
    package let onOpenProject: (UUID) -> Void
    package let onOpenChat: (ChatThreadSummary) -> Void

    package var body: some View {
        GeometryReader { geometry in
            ZStack {
                Button(action: model.dismiss) {
                    Color.black.opacity(0.12)
                        .ignoresSafeArea()
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityHidden(true)

                MainSearchPanel(
                    model: model,
                    sidebarViewModel: sidebarViewModel,
                    panelWidth: min(MainSearchDesign.panelWidth, max(geometry.size.width - 32, 0)),
                    appearanceForProject: appearanceForProject,
                    onDismiss: model.dismiss,
                    onOpenMeeting: { id in
                        model.dismiss()
                        onOpenMeeting(id)
                    },
                    onOpenScreenshot: { screenshot in
                        model.dismiss()
                        onOpenScreenshot(screenshot)
                    },
                    onOpenProject: { id in
                        model.dismiss()
                        onOpenProject(id)
                    },
                    onOpenChat: { thread in
                        model.dismiss()
                        onOpenChat(thread)
                    }
                )
            }
        }
    }

}
