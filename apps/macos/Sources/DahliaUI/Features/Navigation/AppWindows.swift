import SwiftUI

package enum WindowID {
    package static let main = "main"
    package static let audioRecognitionTest = "audio-recognition-test"
    package static let applicationLogs = "application-logs"
    /// The stored value keeps its old name so macOS restores open chat windows.
    package static let chat = "codex-chat"
    package static let agentView = "agent-view"
    package static let canvas = "meeting-canvas"
}

package enum MainWindowMetrics {
    package static let minimumWidth: CGFloat = 720
    package static let minimumHeight: CGFloat = 520
    package static let defaultWidth: CGFloat = 1120
    package static let defaultHeight: CGFloat = 740
}

package struct MainWindowOpenWindowRegistrationModifier: ViewModifier {
    @Environment(MainWindowOpener.self) private var windowOpener
    @Environment(\.openWindow) private var openWindow

    package func body(content: Content) -> some View {
        content.onAppear {
            windowOpener.register(openWindow: openWindow)
        }
    }
}
