import SwiftUI

struct ChatThreadRow: View {
    let thread: ChatThreadSummary
    let meetingNamesByID: [UUID: String]
    let activity: ChatThreadActivity?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            if thread.parentThreadID != nil {
                Image(systemName: "arrow.turn.down.right")
                    .accessibilityLabel(L10n.chatChildThread)
            }
            Text(ChatMeetingReference.displayText(
                for: thread.title.nilIfBlank ?? L10n.newChat,
                namesByID: meetingNamesByID
            ))
            .lineLimit(1)
            Spacer(minLength: 12)
            ChatThreadStatusView(thread: thread, activity: activity)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .background(
            isHovering ? DahliaDesign.contentHighlightColor : .clear,
            in: RoundedRectangle(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
        )
        .onHover { isHovering = $0 }
        .padding(.bottom, 1)
        .accessibilityElement(children: .combine)
    }
}
