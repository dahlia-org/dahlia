import DahliaFoundation
import SwiftUI

package struct MeetingListPaginationRow: View {
    package let error: String?
    package let hasItems: Bool
    package let isLoadingMore: Bool
    package let hasMore: Bool
    package let limitMessage: String?
    package let loadTrigger: String
    package let onRetry: () -> Void
    package let onLoadMore: () -> Void

    package var body: some View {
        if let error, hasItems {
            Button(
                L10n.retryLoadingMeetings,
                systemImage: "arrow.clockwise",
                action: onRetry
            )
            .help(error)
        } else if isLoadingMore {
            loadingRow
        } else if hasMore {
            loadingRow
                .id(loadTrigger)
                .onAppear(perform: onLoadMore)
        } else if let limitMessage {
            Text(limitMessage)
                .font(.dahliaSecondary)
                .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var loadingRow: some View {
        HStack {
            Spacer()
            ProgressView()
                .controlSize(.small)
            Text(L10n.loadingMoreMeetings)
                .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
            Spacer()
        }
    }

    package init(
        error: String? = nil,
        hasItems: Bool,
        isLoadingMore: Bool,
        hasMore: Bool,
        limitMessage: String? = nil,
        loadTrigger: String,
        onRetry: @escaping () -> Void,
        onLoadMore: @escaping () -> Void
    ) {
        self.error = error
        self.hasItems = hasItems
        self.isLoadingMore = isLoadingMore
        self.hasMore = hasMore
        self.limitMessage = limitMessage
        self.loadTrigger = loadTrigger
        self.onRetry = onRetry
        self.onLoadMore = onLoadMore
    }
}
