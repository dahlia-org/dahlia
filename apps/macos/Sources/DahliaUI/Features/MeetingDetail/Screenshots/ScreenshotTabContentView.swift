import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ScreenshotTabContentView: View {
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    @Bindable var screenshotStore: ScreenshotStore
    package let pageHeader: AnyView
    package let meetingID: UUID?
    package let recordingSessions: [RecordingSessionTimeline]
    package let fallbackTimeBase: Date
    @Binding var minimumItemWidth: Double
    @Binding var isSelecting: Bool
    @Binding var selectedScreenshotIDs: Set<UUID>
    package let referencedScreenshotIDs: Set<UUID>
    package let isDeletionDisabled: Bool
    package let open: (MeetingScreenshotRecord, CGImage?) -> Void
    package let download: (MeetingScreenshotRecord) -> Void
    package let delete: (MeetingScreenshotRecord) -> Void
    package let deleteSelected: () -> Void

    package var body: some View {
        if screenshotStore.records.isEmpty {
            ScrollView {
                VStack(spacing: 0) {
                    pageHeader
                    ContentUnavailableView {
                        Label(L10n.screenshots, systemImage: "photo.on.rectangle.angled")
                    } description: {
                        Text(L10n.noScreenshotsYet)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                }
                .frame(maxWidth: mainContentWidth.maxWidth)
                .frame(maxWidth: .infinity)
            }
        } else {
            ScreenshotCollectionView(
                pageHeader: AnyView(VStack(spacing: 0) { pageHeader
                    ScreenshotManagementToolbar(
                        minimumWidth: $minimumItemWidth,
                        isSelecting: $isSelecting,
                        selectedCount: selectedScreenshotIDs.count,
                        canSelectAll: selectedScreenshotIDs.count < deletableScreenshotIDs.count,
                        isDeletionDisabled: isDeletionDisabled,
                        selectAll: selectAllScreenshots,
                        deleteSelected: deleteSelected
                    )
                    .padding(12)
                }),
                meetingID: meetingID,
                screenshots: screenshotStore.records,
                contentRevision: screenshotStore.contentRevision,
                recordingSessions: recordingSessions,
                fallbackTimeBase: fallbackTimeBase,
                minimumItemWidth: minimumItemWidth,
                contentMaxWidth: mainContentWidth.maxWidth,
                isSelecting: $isSelecting,
                referencedScreenshotIDs: referencedScreenshotIDs,
                isDeletionDisabled: isDeletionDisabled,
                selectedScreenshotIDs: $selectedScreenshotIDs,
                open: open,
                download: download,
                delete: delete
            )

        }
    }

    private var deletableScreenshotIDs: Set<UUID> {
        Set(screenshotStore.records.map(\.id)).subtracting(referencedScreenshotIDs)
    }

    private func selectAllScreenshots() {
        selectedScreenshotIDs = deletableScreenshotIDs
    }
}
