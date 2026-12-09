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
        .environment(mainWindowNavigation)
        .environment(container.settings)
        .environment(container.workspaceSettings)
        .environment(container.tracingSettings)
        .environment(container.pi)
        .environment(\.resourceLocator, container.pi.runtime.resources)
        .environment(container.calendarProviders)
        .environment(container.macCalendar)
        .environment(container.calendarSources)
        .environment(container.calendarReservations)
        .environment(container.liveCanvas)
        .environment(container.windowOpener)
        .environment(container.googleAccounts)
        .environment(container.packageSettings)
        .environment(container.helpTimeline)
        .environment(\.screenshotImageLoader, container.imageLoader)
        .environment(\.audioProcessActivityMonitor, container.audioProcessMonitor)
        .dahliaAppearance()
        .environment(container.settings.preferences)
        .dahliaSimpleWindowStyle()
    }

    func canvasWindow(meetingID: UUID?) -> some View {
        Group {
            if let meetingID {
                MeetingCanvasWindowView(meetingID: meetingID, store: appDatabase.map { MeetingCanvasPresentationStore(database: $0.dataStore) })
            } else {
                ContentUnavailableView(L10n.canvasUnavailable, systemImage: "rectangle.on.rectangle.slash")
            }
        }
        .environment(mainWindowNavigation)
        .environment(container.settings)
        .environment(container.workspaceSettings)
        .environment(container.tracingSettings)
        .environment(container.pi)
        .environment(\.resourceLocator, container.pi.runtime.resources)
        .environment(container.calendarProviders)
        .environment(container.macCalendar)
        .environment(container.calendarSources)
        .environment(container.calendarReservations)
        .environment(container.liveCanvas)
        .environment(container.windowOpener)
        .environment(container.googleAccounts)
        .environment(container.packageSettings)
        .environment(container.helpTimeline)
        .environment(\.screenshotImageLoader, container.imageLoader)
        .environment(\.audioProcessActivityMonitor, container.audioProcessMonitor)
        .dahliaAppearance()
        .environment(container.settings.preferences)
        .dahliaSimpleWindowStyle()
    }

    func slidesWindow(artifactID: UUID?) -> some View {
        Group {
            if let artifactID {
                SlidesWindowView(artifactID: artifactID, store: appDatabase.map { ArtifactPresentationStore(database: $0.dataStore) })
            } else {
                ContentUnavailableView(L10n.slidesUnavailable, systemImage: "rectangle.on.rectangle.slash")
            }
        }
        .environment(mainWindowNavigation)
        .environment(container.settings)
        .environment(container.workspaceSettings)
        .environment(container.tracingSettings)
        .environment(container.pi)
        .environment(\.resourceLocator, container.pi.runtime.resources)
        .environment(container.calendarProviders)
        .environment(container.macCalendar)
        .environment(container.calendarSources)
        .environment(container.calendarReservations)
        .environment(container.liveCanvas)
        .environment(container.windowOpener)
        .environment(container.googleAccounts)
        .environment(container.packageSettings)
        .environment(container.helpTimeline)
        .environment(\.screenshotImageLoader, container.imageLoader)
        .environment(\.audioProcessActivityMonitor, container.audioProcessMonitor)
        .dahliaAppearance()
        .environment(container.settings.preferences)
        .dahliaSimpleWindowStyle()
    }

    var microphoneWindow: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                Spacer()
            }
            MicrophoneRecognitionTestView(captionViewModel: viewModel)
        }
        .dahliaAppearance()
        .environment(container.settings)
        .environment(container.workspaceSettings)
        .environment(container.tracingSettings)
        .environment(container.pi)
        .environment(\.resourceLocator, container.pi.runtime.resources)
        .environment(container.settings.preferences)
        .environment(container.helpTimeline)
        .dahliaSimpleWindowStyle()
    }

    var logsWindow: some View {
        ApplicationLogView()
            .dahliaAppearance()
            .environment(container.settings.preferences)
            .dahliaSimpleWindowStyle()
    }

}
