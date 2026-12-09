import DahliaFoundation
import SwiftUI

package struct MeetingListStatusOverlay: View {
    package let isLoaded: Bool
    package let error: String?
    package let isEmpty: Bool
    package let isSearching: Bool
    package let onRetry: () -> Void
    package let onClearSearch: () -> Void

    package var body: some View {
        if !isLoaded {
            ProgressView(isSearching ? L10n.searchingMeetings : L10n.loadingMeetings)
        } else if let error, isEmpty {
            ContentUnavailableView {
                Label(L10n.meetingListLoadFailed, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button(L10n.retry, action: onRetry)
            }
        } else if isEmpty, isSearching {
            ContentUnavailableView {
                Label(L10n.noMeetingsMatchSearch, systemImage: "magnifyingglass")
            } description: {
                Text(L10n.adjustMeetingSearch)
            } actions: {
                Button(L10n.clearSearch, action: onClearSearch)
            }
        }
    }

    package init(
        isLoaded: Bool,
        error: String? = nil,
        isEmpty: Bool,
        isSearching: Bool,
        onRetry: @escaping () -> Void,
        onClearSearch: @escaping () -> Void
    ) {
        self.isLoaded = isLoaded
        self.error = error
        self.isEmpty = isEmpty
        self.isSearching = isSearching
        self.onRetry = onRetry
        self.onClearSearch = onClearSearch
    }
}
