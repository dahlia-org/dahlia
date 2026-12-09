import AppKit
import DahliaFoundation
import Observation
import SwiftUI

/// `View` 以外の文脈からメインウィンドウを開くための小さなブリッジ。
@MainActor
@Observable
package final class MainWindowOpener {

    private var openWindowAction: OpenWindowAction?
    /// Windows a link asked for before SwiftUI handed over `openWindow`: (window ID, value).
    private var pendingWindows: [(id: String, value: UUID)] = []

    package init() {}

    package func register(openWindow: OpenWindowAction) {
        openWindowAction = openWindow
        for window in pendingWindows {
            openWindow(id: window.id, value: window.value)
        }
        pendingWindows.removeAll()
    }

    @discardableResult
    package func handle(_ url: URL) -> Bool {
        let window: (id: String, value: UUID)
        if let meetingID = MeetingCanvasLink.meetingID(from: url) {
            window = (WindowID.canvas, meetingID)
        } else if let artifactID = SlidesLink.artifactID(from: url) {
            window = (WindowID.slides, artifactID)
        } else {
            return false
        }
        if let openWindowAction {
            openWindowAction(id: window.id, value: window.value)
        } else {
            if !pendingWindows.contains(where: { $0 == window }) { pendingWindows.append(window) }
            openMainWindow()
        }
        NSApp?.activate(ignoringOtherApps: true)
        return true
    }

    package func openMainWindow() {
        if let openWindowAction {
            openWindowAction(id: WindowID.main)
        } else {
            focusExistingMainWindow()
        }

        guard let application = NSApp else { return }
        application.activate(ignoringOtherApps: true)
        focusExistingMainWindow()

        // SwiftUI can restore the source window (for example Settings) after its
        // button action finishes. Reassert the main-window focus on the next turn.
        Task { @MainActor [weak self] in
            await Task.yield()
            self?.focusExistingMainWindow()
        }
    }

    package func openMainWindowWithoutActivation() {
        if let openWindowAction {
            openWindowAction(id: WindowID.main)
        } else {
            mainWindow()?.orderFront(nil)
        }
    }

    package func openChatWindow(sessionID: ChatSessionID) {
        openWindowAction?(id: WindowID.chat, value: sessionID)
    }

    package func focusExistingMainWindow() {
        guard let mainWindow = mainWindow() else { return }
        mainWindow.orderFrontRegardless()
        mainWindow.makeKeyAndOrderFront(nil)
    }

    private func mainWindow() -> NSWindow? {
        guard let application = NSApp else { return nil }
        // Settings などを誤って前面化しないよう、メインウィンドウの
        // 識別子を持つものだけを対象にする（SwiftUI は "main-AppWindow-1" 形式を付与する）。
        return application.windows.first { window in
            guard let identifier = window.identifier?.rawValue else { return false }
            return identifier == WindowID.main || identifier.hasPrefix("\(WindowID.main)-")
        }
    }
}
