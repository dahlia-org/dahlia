import SwiftUI

struct ChatUserMessageContent: View {
    let rawText: String
    let images: [ChatImageAttachment]
    let meetingNamesByID: [UUID: String]
    let meetingReferencesByID: [UUID: ChatMeetingReference]

    var body: some View {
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
}
