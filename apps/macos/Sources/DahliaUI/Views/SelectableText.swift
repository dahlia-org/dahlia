import AppKit
import SwiftUI

package struct SelectableText: View {
    package let id: String
    package let text: NSAttributedString
    package let selection: TextSelectionGroup

    package var body: some View {
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        let baseline = (font ?? .dahliaBody).ascender
        SelectableTextContent(id: id, text: text, selection: selection)
            .alignmentGuide(.firstTextBaseline) { _ in baseline }
    }

}
