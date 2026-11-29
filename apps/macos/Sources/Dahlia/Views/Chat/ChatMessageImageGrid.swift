import SwiftUI

struct ChatMessageImageGrid: View {
    let attachments: [ChatImageAttachment]

    var body: some View {
        FlowLayout(spacing: 6, rowSpacing: 6) {
            ForEach(attachments) { attachment in
                ChatAttachmentImage(
                    attachment: attachment,
                    size: ChatDesign.messageImageSize
                )
            }
        }
    }
}
