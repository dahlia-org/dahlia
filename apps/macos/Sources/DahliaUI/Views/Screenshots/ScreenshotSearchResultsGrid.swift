import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ScreenshotSearchResultsGrid: View {
    package let results: [ScreenshotSearchResult]
    package let selectedResultID: MainSearchResultID?
    package let hasMore: Bool
    package let isLoading: Bool
    package let imageAvailabilityProvider: (UUID, String) async -> Bool
    package let imageDataProvider: (UUID) async -> Data?
    package let onOpen: (ScreenshotSearchResult) -> Void
    package let onLoadMore: () -> Void

    package var body: some View {
        LazyVGrid(columns: MainSearchDesign.screenshotColumns, spacing: MainSearchDesign.screenshotGridSpacing) {
            ForEach(results) { screenshot in
                ScreenshotSearchResultTile(
                    result: screenshot,
                    isSelected: selectedResultID == .screenshot(screenshot.id),
                    imageAvailabilityProvider: imageAvailabilityProvider,
                    imageDataProvider: imageDataProvider,
                    action: { onOpen(screenshot) }
                )
                .id(MainSearchResultID.screenshot(screenshot.id))
                .onAppear { ApplicationDiagnostics.mark(.screenshots) }
            }
        }

        if hasMore {
            Button(L10n.loadMore, action: onLoadMore)
                .buttonStyle(.plain)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .disabled(isLoading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }

}
