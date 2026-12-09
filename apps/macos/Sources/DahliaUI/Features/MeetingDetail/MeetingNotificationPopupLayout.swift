import AppKit

package enum MeetingNotificationPopupLayout {
    package static let width: CGFloat = 640
    package static let minimumHeight: CGFloat = 340
    package static let cornerRadius: CGFloat = 28

    package static func origin(panelSize: NSSize, visibleScreenFrame: NSRect) -> NSPoint {
        NSPoint(
            x: visibleScreenFrame.midX - panelSize.width / 2,
            y: visibleScreenFrame.midY - panelSize.height / 2
        )
    }
}
