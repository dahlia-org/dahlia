import AppKit
import SwiftUI

package struct ChatRowHoverTracker: NSViewRepresentable {
    @Binding var isHovered: Bool

    package func makeNSView(context _: Context) -> ChatRowHoverView {
        ChatRowHoverView()
    }

    package func updateNSView(_ view: ChatRowHoverView, context _: Context) {
        view.onHover = { hovered in
            if isHovered != hovered { isHovered = hovered }
        }
        view.scheduleHoverUpdate()
    }

    package static func dismantleNSView(_ view: ChatRowHoverView, coordinator _: ()) {
        view.invalidate()
    }

    package init(isHovered: Binding<Bool>) {
        _isHovered = isHovered
    }
}

@MainActor
package final class ChatRowHoverView: NSView {
    package var onHover: ((Bool) -> Void)?
    private var hoverArea: NSTrackingArea?
    private var hoverTask: Task<Void, Never>?

    override package func hitTest(_: NSPoint) -> NSView? { nil }

    override package func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: bounds.intersection(visibleRect), options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
        scheduleHoverUpdate()
    }

    override package func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleHoverUpdate()
    }

    override package func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        scheduleHoverUpdate()
    }

    override package func mouseEntered(with _: NSEvent) { scheduleHoverUpdate() }
    override package func mouseExited(with _: NSEvent) { scheduleHoverUpdate() }

    package func containsPointer(at screenPoint: NSPoint) -> Bool {
        guard let window, !isHiddenOrHasHiddenAncestor else { return false }
        return bounds.intersection(visibleRect).contains(convert(window.convertPoint(fromScreen: screenPoint), from: nil))
    }

    package func scheduleHoverUpdate() {
        hoverTask?.cancel()
        // Publish after AppKit/SwiftUI layout, using current geometry even if the pointer has not moved.
        hoverTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self else { return }
            onHover?(containsPointer(at: NSEvent.mouseLocation))
        }
    }

    package func invalidate() {
        hoverTask?.cancel()
        hoverTask = nil
        onHover = nil
    }
}
