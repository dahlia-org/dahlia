import AppKit
import DahliaFoundation
import SwiftUI

package struct ChatApprovalMethodPanel: View {
    @Bindable var session: ChatSessionController
    package let selectedMethod: ChatApprovalMethod
    package let width: CGFloat
    package let onDismiss: () -> Void

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.chatApprovalMethod)
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.optionalTextColor)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(ChatApprovalMethod.allCases) { method in
                ChatApprovalMethodRow(
                    method: method,
                    isSelected: method == selectedMethod,
                    action: { select(method) }
                )
            }

            Text(L10n.chatApprovalSandboxScope)
                .font(.dahliaSecondary)
                .foregroundStyle(DahliaDesign.optionalTextColor)
                .padding(.horizontal, 10)
                .padding(.top, 6)
        }
        .padding(10)
        .frame(width: width, alignment: .leading)
        .chatPanelStyle()
    }

    private func select(_ method: ChatApprovalMethod) {
        session.selectApprovalMethod(method)
        onDismiss()
    }

}

package enum ChatApprovalMethodPanelLayout {
    package static let windowInset: CGFloat = 16

    package static var preferredWidth: CGFloat {
        let font = NSFont.dahliaBody
        let widestTextWidth = ChatApprovalMethod.allCases.reduce(0) { width, method in
            let methodWidth = max(
                textWidth(method.title, font: font),
                textWidth(method.description, font: font)
            )
            return max(width, methodWidth)
        }
        return ceil(widestTextWidth + 100)
    }

    package static func width(windowBounds: CGRect) -> CGFloat {
        guard windowBounds.width > 0 else { return preferredWidth }
        return min(preferredWidth, max(0, windowBounds.width - windowInset * 2))
    }

    package static func horizontalOffset(windowBounds: CGRect, panelWidth: CGFloat) -> CGFloat {
        guard windowBounds.width > 0 else { return 0 }
        let minimumX = windowBounds.minX + windowInset
        let maximumX = windowBounds.maxX - windowInset - panelWidth
        return min(max(0, minimumX), maximumX)
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }
}
