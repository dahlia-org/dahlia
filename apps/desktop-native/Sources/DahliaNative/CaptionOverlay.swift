import AppKit
import SwiftUI

struct CaptionFrame: Decodable, Equatable, Sendable {
    static let width: CGFloat = 960
    let mic: [CaptionLine]?
    let system: [CaptionLine]?
    let textSize: Int
    let language: String
    let anchor: CGPoint?

    static func layout(fitting: CGSize, on screen: CGRect, anchor: CGPoint?) -> CGRect {
        let bounds = screen.insetBy(dx: 8, dy: 8)
        let width = min(ceil(fitting.width), bounds.width)
        let height = min(ceil(fitting.height), bounds.height)
        let left = anchor?.x ?? screen.midX - width / 2
        let bottom = anchor.map { $0.y - height } ?? screen.minY + 96
        return CGRect(x: min(max(left, bounds.minX), bounds.maxX - width),
                      y: min(max(bottom, bounds.minY), bounds.maxY - height), width: width, height: height)
    }
}

@MainActor
final class CaptionOverlay: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private var content: NSHostingView<CaptionSurface>?
    private var anchor: CGPoint?
    private var repositioning = false
    private var reportingPosition = false

    static func run() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let overlay = CaptionOverlay()
        Task.detached {
            let decoder = JSONDecoder()
            while let line = readLine() {
                guard let frame = try? decoder.decode(CaptionFrame.self, from: Data(line.utf8)) else { exit(1) }
                await overlay.display(frame)
            }
            await overlay.close()
        }
        app.run()
    }

    override init() {
        super.init()
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.title = "Dahlia · Live Captions"
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .ignoresCycle]
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    private func display(_ frame: CaptionFrame) {
        let first = content == nil
        if first { anchor = frame.anchor }
        let surface = CaptionSurface(frame: frame) { [weak self] in self?.close() }
        if let content {
            content.rootView = surface
        } else {
            let hosting = NSHostingView(rootView: surface)
            hosting.setFrameSize(hosting.fittingSize)
            panel.contentView = hosting
            content = hosting
        }
        reposition()
        if first {
            panel.orderFrontRegardless()
            FileHandle.standardOutput.write(Data("ready\n".utf8))
        }
    }

    @objc private func reposition() {
        guard let content, let screen = anchor.flatMap({ point in NSScreen.screens.first { $0.visibleFrame.contains(point) } })
            ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var surface = content.rootView
        surface.width = min(CaptionFrame.width, visible.width - 16)
        surface.limit = max(surface.frame.mic?.count ?? 0, surface.frame.system?.count ?? 0)
        content.rootView = surface
        while surface.limit > 1 && content.fittingSize.height > visible.height - 16 {
            surface.limit -= 1
            content.rootView = surface
        }
        let frame = CaptionFrame.layout(fitting: content.fittingSize, on: visible, anchor: anchor)
        guard frame != panel.frame else { return }
        repositioning = true
        panel.setFrame(frame, display: true)
        repositioning = false
    }

    func windowDidMove(_: Notification) {
        guard !repositioning, panel.isVisible else { return }
        anchor = CGPoint(x: panel.frame.minX, y: panel.frame.maxY)
        guard !reportingPosition else { return }
        reportingPosition = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            if let anchor, var data = try? JSONEncoder().encode(anchor) {
                data.append(10)
                let message = data
                await Task.detached { FileHandle.standardOutput.write(message) }.value
            }
            reportingPosition = false
        }
    }

    private func close() {
        panel.orderOut(nil)
        exit(0)
    }
}
