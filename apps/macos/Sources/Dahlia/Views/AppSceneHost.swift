import AppKit
import DahliaFoundation
import DahliaUI
import SwiftUI

/// All scene types exist during launch, but none receives a partially prepared graph.
struct AppSceneHost<Content: View>: View {
    let bootstrap: AppBootstrap
    var showsStartup = false
    @ViewBuilder let content: (AppPresentation) -> Content

    var body: some View {
        if let presentation = bootstrap.presentation {
            PreparedAppScene(presentation: presentation, content: content)
        } else if showsStartup {
            AppStartupView(
                state: bootstrap.startup.state,
                onContinue: bootstrap.startup.continueAfterWarning,
                onQuit: { NSApplication.shared.terminate(nil) }
            )
            .frame(minWidth: MainWindowMetrics.minimumWidth, minHeight: MainWindowMetrics.minimumHeight)
        } else {
            ProgressView()
        }
    }
}

private struct PreparedAppScene<Content: View>: View {
    let presentation: AppPresentation
    @Bindable private var viewModel: RecordingStore
    let content: (AppPresentation) -> Content

    init(presentation: AppPresentation, content: @escaping (AppPresentation) -> Content) {
        self.presentation = presentation
        self.viewModel = presentation.viewModel
        self.content = content
    }

    var body: some View { content(presentation) }
}
