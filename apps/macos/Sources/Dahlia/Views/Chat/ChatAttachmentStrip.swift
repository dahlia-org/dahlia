import SwiftUI

struct ChatAttachmentStrip: View {
    let attachments: [ChatImageAttachment]
    let onRemove: (UUID) -> Void

    var body: some View {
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
