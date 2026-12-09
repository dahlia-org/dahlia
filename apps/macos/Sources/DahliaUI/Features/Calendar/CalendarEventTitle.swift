import AppKit
import DahliaFoundation
import Foundation

package enum CalendarEventTitle {
    package static func attributed(_ title: String, for event: CalendarEvent) -> AttributedString {
        // Native menu labels preserve AppKit text attributes, not view-level styling.
        var text = AttributedString(title)
        if !event.isAttending {
            text.appKit.foregroundColor = NSColor.secondaryLabelColor
        }
        if event.isDeclined {
            text.appKit.strikethroughStyle = .single
        }
        return text
    }
}
