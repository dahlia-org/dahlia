import SwiftUI

struct ChatHistoryView: View {
    let threads: [ChatThreadSummary]
    let meetingNamesByID: [UUID: String]
    let hasMore: Bool
    let isLoading: Bool
    let contentMaxWidth: CGFloat?
    let activityForThread: (String) -> ChatThreadActivity?
    let onNewChat: () -> Void
    let onOpenThread: (ChatThreadSummary) -> Void
    let onLoadMore: () -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Button(L10n.newChat, systemImage: "plus.message", action: onNewChat)
                    .buttonStyle(.plain)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .padding(.vertical, 12)

                if threads.isEmpty, !isLoading {
                    Text(L10n.noRecentChats)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .padding(.vertical, 12)
                }

                ForEach(threads) { thread in
                    Button {
                        onOpenThread(thread)
                    } label: {
                        ChatThreadRow(
                            thread: thread,
                            meetingNamesByID: meetingNamesByID,
                            activity: activityForThread(thread.id)
                        )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                }

                if hasMore {
                    Button(L10n.loadMore, action: onLoadMore)
                        .buttonStyle(.plain)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .padding(.vertical, 12)
                }

                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .accessibilityLabel(L10n.chatModelLoading)
                }
            }
            .padding(.horizontal, ChatDesign.contentHorizontalPadding)
            .frame(maxWidth: contentMaxWidth ?? .infinity)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
