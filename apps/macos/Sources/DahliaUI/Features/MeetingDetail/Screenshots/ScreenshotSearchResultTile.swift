import AppKit
import DahliaDomain
import SwiftUI

package struct ScreenshotSearchResultTile: View {
    package let result: ScreenshotSearchResult
    package let isSelected: Bool
    package let imageAvailabilityProvider: (UUID, String) async -> Bool
    package let imageDataProvider: (UUID) async -> Data?
    package let action: () -> Void

    @Environment(\.screenshotImageLoader) private var imageLoaderService
    @State private var imageLoader = ScreenshotImageLoadModel()
    @Environment(DahliaWindowHeaderHelpTimeline.self) private var helpTimeline: DahliaWindowHeaderHelpTimeline?
    @State private var hoverController = DahliaWindowHeaderHelpController()
    @State private var isHovered = false

    package var body: some View {
        let isHoverCardPresented = hoverController.visibleHelpID == result.id

        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ScreenshotSearchResultImage(imageState: imageLoader.state)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: DahliaDesign.Media.cornerRadius))

                Text(result.capturedAt.formatted(date: .numeric, time: .shortened))
                    .font(.dahliaSecondary)
                    .monospacedDigit()
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .lineLimit(1)
            }
            .padding(5)
            .contentShape(.rect)
            .background(
                isSelected || isHovered ? DahliaDesign.contentHighlightColor : .clear,
                in: .rect(cornerRadius: MainSearchDesign.rowCornerRadius)
            )
        }
        .buttonStyle(.plain)
        .onHover(perform: updateHover)
        .popover(
            isPresented: Binding(
                get: { isHoverCardPresented },
                set: { isPresented in
                    if !isPresented {
                        let shouldOpen = Self.shouldOpenAfterPopoverDismissal(
                            isHovered: isHovered,
                            pressedMouseButtons: NSEvent.pressedMouseButtons
                        )
                        hoverController.dismissAll()
                        if shouldOpen {
                            action()
                        }
                    }
                }
            ),
            arrowEdge: .top
        ) {
            ScreenshotSearchHoverCard(result: result, imageState: imageLoader.state)
        }
        .accessibilityLabel(accessibilityLabel)
        .task(id: "\(result.id)-\(result.cropRect?.cacheKey ?? "")") {
            if let contentHash = result.contentHash {
                await imageLoader.load(
                    using: imageLoaderService,
                    screenshotID: result.id,
                    contentHash: contentHash,
                    cropRect: result.cropRect,
                    maxPixelSize: MainSearchDesign.screenshotImageMaxPixelSize,
                    isAvailable: { await imageAvailabilityProvider(result.id, contentHash) }
                ) { await imageDataProvider(result.id) }
                return
            }
            guard let data = await imageDataProvider(result.id), !Task.isCancelled else { return }
            await imageLoader.load(
                using: imageLoaderService,
                screenshotID: result.id,
                cropRect: result.cropRect,
                data: data,
                maxPixelSize: MainSearchDesign.screenshotImageMaxPixelSize
            )
        }
        .onDisappear {
            hoverController.dismissAll()
            imageLoader.unload()
        }
    }

    private func updateHover(_ isHovering: Bool) {
        isHovered = isHovering
        if isHovering {
            hoverController.hoverBegan(timeline: helpTimeline, for: result.id)
        } else {
            hoverController.hoverEnded(for: result.id)
        }
    }

    package static func shouldOpenAfterPopoverDismissal(isHovered: Bool, pressedMouseButtons: Int) -> Bool {
        isHovered && pressedMouseButtons & 1 == 1
    }

    private var accessibilityLabel: String {
        "\(result.meetingTitle), \(result.capturedAt.formatted(date: .numeric, time: .shortened)), \(result.snippet)"
    }

    package init(
        result: ScreenshotSearchResult,
        isSelected: Bool,
        imageAvailabilityProvider: @escaping (UUID, String) async -> Bool,
        imageDataProvider: @escaping (UUID) async -> Data?,
        action: @escaping () -> Void
    ) {
        self.result = result
        self.isSelected = isSelected
        self.imageAvailabilityProvider = imageAvailabilityProvider
        self.imageDataProvider = imageDataProvider
        self.action = action
    }
}
