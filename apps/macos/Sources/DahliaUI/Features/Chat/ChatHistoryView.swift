import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatHistoryView: View {
    package let threads: [ChatThreadSummary]
    package let meetingNamesByID: [UUID: String]
    package let hasMore: Bool
    package let isLoading: Bool
    package let contentMaxWidth: CGFloat?
    package let activityForThread: (String) -> ChatThreadActivity?
    package let onNewChat: () -> Void
    package let onOpenThread: (ChatThreadSummary) -> Void
    package let onLoadMore: () -> Void

    package var body: some View {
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

    package init(
        threads: [ChatThreadSummary],
        meetingNamesByID: [UUID: String],
        hasMore: Bool,
        isLoading: Bool,
        contentMaxWidth: CGFloat? = nil,
        activityForThread: @escaping (String) -> ChatThreadActivity?,
        onNewChat: @escaping () -> Void,
        onOpenThread: @escaping (ChatThreadSummary) -> Void,
        onLoadMore: @escaping () -> Void
    ) {
        self.threads = threads
        self.meetingNamesByID = meetingNamesByID
        self.hasMore = hasMore
        self.isLoading = isLoading
        self.contentMaxWidth = contentMaxWidth
        self.activityForThread = activityForThread
        self.onNewChat = onNewChat
        self.onOpenThread = onOpenThread
        self.onLoadMore = onLoadMore
    }
}
