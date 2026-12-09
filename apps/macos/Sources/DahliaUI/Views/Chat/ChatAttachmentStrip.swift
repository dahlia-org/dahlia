import DahliaAI
import DahliaFoundation
import SwiftUI

package struct ChatAttachmentStrip: View {
    package let attachments: [ChatImageAttachment]
    package let onRemove: (UUID) -> Void

    package var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    ChatAttachmentThumbnail(
                        attachment: attachment,
                        onRemove: onRemove
                    )
                }
            }
            .padding(.horizontal, 4)
        }
        .frame(height: ChatDesign.attachmentThumbnailSize)
        .scrollIndicators(.hidden)
        .accessibilityLabel(L10n.chatAttachedImages)
    }

}
