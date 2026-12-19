import AppKit
import DahliaFoundation
import Observation
import SwiftUI

/// `View` 以外の文脈からメインウィンドウを開くための小さなブリッジ。
@MainActor
@Observable
package final class MainWindowOpener {

    private var openWindowAction: OpenWindowAction?
    package var onOpenAgentLink: ((AgentLink) -> Void)?
    private var pendingCanvasMeetings: [UUID] = []

    package init() {}

    package func register(openWindow: OpenWindowAction) {
        openWindowAction = openWindow
        for meetingID in pendingCanvasMeetings {
            openWindow(id: WindowID.canvas, value: meetingID)
        }
        pendingCanvasMeetings.removeAll()
    }

    @discardableResult
    package func handle(_ url: URL) -> Bool {
        if let link = AgentLink(url), let onOpenAgentLink {
            onOpenAgentLink(link)
            openMainWindow()
            return true
        }
        guard let meetingID = MeetingCanvasLink.meetingID(from: url) else { return false }
        if let openWindowAction {
            openWindowAction(id: WindowID.canvas, value: meetingID)
        } else {
            if !pendingCanvasMeetings.contains(meetingID) { pendingCanvasMeetings.append(meetingID) }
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
