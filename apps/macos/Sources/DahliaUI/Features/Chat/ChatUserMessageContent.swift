import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatUserMessageContent: View {
    package let rawText: String
    package let images: [ChatImageAttachment]
    package let meetingNamesByID: [UUID: String]
    package let meetingReferencesByID: [UUID: ChatMeetingReference]

    package var body: some View {
        let content = ChatMeetingReference.previewContent(in: rawText)
        let displayInstruction = ChatMeetingReference.displayText(
            for: content.instruction,
            namesByID: meetingNamesByID
        )

        VStack(alignment: .leading, spacing: 6) {
            if !images.isEmpty {
                ChatMessageImageGrid(attachments: images)
            }

            if !content.referenceIDs.isEmpty {
                FlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(content.referenceIDs.indices, id: \.self) { index in
                        let id = content.referenceIDs[index]
                        ChatMeetingReferencePreviewBadge(
                            name: meetingNamesByID[id] ?? L10n.meetingUnavailable,
                            reference: meetingReferencesByID[id]
                        )
                    }
                }
            }

            if !displayInstruction.isEmpty {
                Text(displayInstruction)
                    .textSelection(.enabled)
            }
        }
    }

    package init(
        rawText: String,
        images: [ChatImageAttachment],
        meetingNamesByID: [UUID: String],
        meetingReferencesByID: [UUID: ChatMeetingReference]
    ) {
        self.rawText = rawText
        self.images = images
        self.meetingNamesByID = meetingNamesByID
        self.meetingReferencesByID = meetingReferencesByID
    }
}
