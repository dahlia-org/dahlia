import DahliaAI
import SwiftUI

package struct ChatMessageImageGrid: View {
    package let attachments: [ChatImageAttachment]

    package var body: some View {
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
