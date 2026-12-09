import DahliaAI
import DahliaFoundation
import SwiftUI

package struct ChatAttachmentThumbnail: View {
    package let attachment: ChatImageAttachment
    package let onRemove: (UUID) -> Void

    package var body: some View {
        ChatAttachmentImage(
            attachment: attachment,
            size: ChatDesign.attachmentThumbnailSize
        )
        .overlay(alignment: .topTrailing) {
            Button(
                L10n.removeChatAttachedImage,
                systemImage: "xmark.circle.fill",
                action: { onRemove(attachment.id) }
            )
            .labelStyle(.iconOnly)
            .dahliaFixedSymbol()
            .buttonStyle(.plain)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, .black.opacity(0.65))
            .padding(3)
        }
    }

}
