import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ProjectDetailListView: View {
    package let items: [MeetingSidebarItem]
    package let isLoading: Bool
    package let hasMore: Bool
    package let isLimited: Bool
    package let error: String?
    package let onOpenMeeting: (UUID) -> Void
    package let onLoadMore: () -> Void

    package var body: some View {
        if items.isEmpty, isLoading {
            ProgressView(L10n.loadingMeetings)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty, let error {
            ContentUnavailableView {
                Label(L10n.meetingListLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button(L10n.retry, action: onLoadMore)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            ContentUnavailableView(L10n.noMeetingsInProject, systemImage: "calendar.badge.clock")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        Button(action: { onOpenMeeting(item.meetingId) }) {
                            ProjectDetailMeetingRow(item: item)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }

                    if let error {
                        Button(L10n.retry, systemImage: "arrow.clockwise", action: onLoadMore)
                            .help(error)
                            .padding()
                    } else if isLoading {
                        ProgressView()
                            .padding()
                    } else if hasMore {
                        Button(L10n.loadMore, action: onLoadMore)
                            .padding()
                    } else if isLimited {
                        Text(L10n.projectMeetingLimitReached)
                            .font(.dahliaSecondary)
                            .foregroundStyle(.secondary)
                            .padding()
                    }
                }
            }
        }
    }

    package init(
        items: [MeetingSidebarItem],
        isLoading: Bool,
        hasMore: Bool,
        isLimited: Bool,
        error: String? = nil,
        onOpenMeeting: @escaping (UUID) -> Void,
        onLoadMore: @escaping () -> Void
    ) {
        self.items = items
        self.isLoading = isLoading
        self.hasMore = hasMore
        self.isLimited = isLimited
        self.error = error
        self.onOpenMeeting = onOpenMeeting
        self.onLoadMore = onLoadMore
    }
}

package struct ProjectDetailMeetingRow: View {
    package let item: MeetingSidebarItem

    package var body: some View {
        HStack(spacing: 12) {
            Text(item.displayTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(item.effectiveRecordingStartedAt.formatted(date: .long, time: .omitted))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

}
