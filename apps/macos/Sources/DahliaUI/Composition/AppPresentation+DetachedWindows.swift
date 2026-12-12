import AppKit
import DahliaAI
import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

package extension AppPresentation {
    func chatWindow(sessionID: Binding<ChatSessionID?>) -> some View {
        Group {
            if let sessionID = Binding(sessionID) {
                ChatWindowView(
                    coordinator: chatCoordinator,
                    sidebarViewModel: sidebarViewModel,
                    sessionID: sessionID
                )
            } else {
                VStack(spacing: 0) {
                    DahliaWindowHeader(reservesWindowControls: true) {
                        Spacer()
                    }
                    ContentUnavailableView(
                        L10n.chatWindowUnavailable,
                        systemImage: "bubble.left.and.bubble.right"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .detachedWindowEnvironment(self)
    }

    func canvasWindow(meetingID: UUID?) -> some View {
        Group {
            if let meetingID {
                MeetingCanvasWindowView(meetingID: meetingID, store: appDatabase.map { MeetingCanvasPresentationStore(database: $0.dataStore) })
            } else {
                ContentUnavailableView(L10n.canvasUnavailable, systemImage: "rectangle.on.rectangle.slash")
            }
        }
        .detachedWindowEnvironment(self)
    }

    func slidesWindow(artifactID: UUID?) -> some View {
        Group {
            if let artifactID {
                SlidesWindowView(artifactID: artifactID, store: appDatabase.map { ArtifactPresentationStore(database: $0.dataStore) })
            } else {
                ContentUnavailableView(L10n.slidesUnavailable, systemImage: "rectangle.on.rectangle.slash")
            }
        }
        .detachedWindowEnvironment(self)
    }

    var microphoneWindow: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                Spacer()
            }
            MicrophoneRecognitionTestView(captionViewModel: viewModel)
        }
        .dahliaAppearance()
        .runtimeEnvironment(runtime)
        .environment(runtime.settings.preferences)
        .environment(navigation.helpTimeline)
        .dahliaSimpleWindowStyle()
    }

    var logsWindow: some View {
        ApplicationLogView()
            .dahliaAppearance()
            .environment(runtime.settings.preferences)
            .dahliaSimpleWindowStyle()
    }

}

private extension View {
    func detachedWindowEnvironment(_ app: AppPresentation) -> some View {
        environment(app.mainWindowNavigation)
            .runtimeEnvironment(app.runtime)
            .featureEnvironment(app)
            .dahliaAppearance()
            .environment(app.runtime.settings.preferences)
            .dahliaSimpleWindowStyle()
    }
}
