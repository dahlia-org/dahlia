import AppKit
import SwiftUI

struct MeetingNotice: Decodable, Sendable {
    enum Kind: String, Decodable { case call, calendar }
    enum Theme: String, Decodable { case system, light, dark }
    enum Action: String, Decodable { case join, joinAndRecord, record, open, dismiss }

    struct Choice: Decodable, Sendable {
        let action: Action
        let label: String
    }

    let kind: Kind
    let theme: Theme
    let textSize: Int
    let title: String
    let label: String
    let detail: String
    let precaution: String
    let actions: [Choice]

    var valid: Bool {
        (2 ... 3).contains(actions.count) && actions.last?.action == .dismiss &&
            Set(actions.map(\.action)).count == actions.count && actions.allSatisfy { !$0.label.isEmpty }
    }

    func width(on screen: CGRect) -> CGFloat {
        min(textSize > 15 ? 416 : 370, max(1, screen.width - 36))
    }

    func frame(on screen: CGRect, height: CGFloat) -> CGRect {
        let width = width(on: screen)
        return CGRect(x: screen.maxX - width - 18, y: screen.minY + 18,
                      width: width, height: min(ceil(height), screen.height - 36))
    }
}

@MainActor
final class MeetingNoticePanel: NSObject {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let notice: MeetingNotice

    static func run() {
        guard let line = readLine(), let notice = try? JSONDecoder().decode(MeetingNotice.self, from: Data(line.utf8)),
              notice.valid else { exit(1) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = MeetingNoticePanel(notice)
        window.display()
        Task.detached {
            _ = readLine()
            await window.finish(nil)
        }
        app.run()
    }

    private init(_ notice: MeetingNotice) {
        self.notice = notice
        super.init()
        panel.title = "Dahlia"
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        switch notice.theme {
        case .system: break
        case .light: panel.appearance = NSAppearance(named: .aqua)
        case .dark: panel.appearance = NSAppearance(named: .darkAqua)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func display() {
        reposition()
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: "\(notice.label) · \(notice.title) · \(notice.detail) · \(notice.precaution)",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
        FileHandle.standardOutput.write(Data("ready\n".utf8))
    }

    @objc private func reposition() {
        guard let screen = NSScreen.main?.visibleFrame else { exit(1) }
        let view = MeetingNoticeSurface(notice: notice, width: notice.width(on: screen)) { [weak self] in self?.finish($0) }
        let content = NSHostingView(rootView: view)
        content.setFrameSize(content.fittingSize)
        panel.contentView = content
        panel.setFrame(notice.frame(on: screen, height: content.fittingSize.height), display: true)
    }

    private func finish(_ action: MeetingNotice.Action?) {
        panel.orderOut(nil)
        if let action { FileHandle.standardOutput.write(Data("\(action.rawValue)\n".utf8)) }
        exit(0)
    }
}
