import DahliaFoundation
import SwiftUI

private struct ScreenshotOverlayPresentationModifier: ViewModifier {
    @Binding var presentation: ExpandedScreenshotPresentation?
    package let screenshots: () -> [MeetingScreenshotRecord]
    package let summaryScreenshotIDs: () -> [UUID]
    package let onDownload: (MeetingScreenshotRecord) -> Void
    package let cropActions: ScreenshotCropActions
    package let ocrStateProvider: @Sendable (UUID, Bool) async -> ScreenshotOCRState

    package func body(content: Content) -> some View {
        content.overlay {
            if let presentation {
                ScreenshotOverlayView(
                    screenshot: presentation.screenshot,
                    previewImage: presentation.previewImage,
                    requestedAt: presentation.requestedAt,
                    canGoPrevious: neighbor(by: -1) != nil,
                    canGoNext: neighbor(by: 1) != nil,
                    onPrevious: { step(by: -1) },
                    onNext: { step(by: 1) },
                    onDownload: { onDownload(presentation.screenshot) },
                    onDismiss: dismiss,
                    cropActions: cropActions,
                    onCropSaved: { updated in
                        guard self.presentation?.screenshot.id == updated.id else { return }
                        self.presentation = ExpandedScreenshotPresentation(
                            screenshot: updated, requestedAt: .now, scope: presentation.scope
                        )
                    },
                    ocrStateProvider: ocrStateProvider
                )
                .transition(.opacity)
            }
        }
    }

    private func navigationIDs(
        for scope: ExpandedScreenshotPresentation.Scope,
        in records: [MeetingScreenshotRecord]
    ) -> [UUID] {
        switch scope {
        case .allScreenshots:
            return records.map(\.id)
        case .summary:
            let availableIDs = Set(records.map(\.id))
            return summaryScreenshotIDs().filter(availableIDs.contains)
        }
    }

    private func neighbor(by offset: Int) -> MeetingScreenshotRecord? {
        let records = screenshots()
        guard let presentation,
              let neighborID = ScreenshotOverlayNavigation.neighborID(
                  in: navigationIDs(for: presentation.scope, in: records),
                  from: presentation.screenshot.id,
                  offset: offset
              ) else { return nil }
        return records.first { $0.id == neighborID }
    }

    private func step(by offset: Int) {
        guard let presentation,
              let neighbor = neighbor(by: offset) else { return }
        self.presentation = ExpandedScreenshotPresentation(
            screenshot: neighbor,
            previewImage: nil,
            requestedAt: .now,
            scope: presentation.scope
        )
    }

    private func dismiss() {
        guard presentation != nil else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            presentation = nil
        }
    }

}

package extension View {
    func screenshotOverlayPresentation(
        presentation: Binding<ExpandedScreenshotPresentation?>,
        store: ScreenshotCaptureStore,
        summaryScreenshotIDs: @escaping () -> [UUID]
    ) -> some View {
        modifier(ScreenshotOverlayPresentationModifier(
            presentation: presentation,
            screenshots: { store.screenshotStore.records },
            summaryScreenshotIDs: summaryScreenshotIDs,
            onDownload: store.downloadScreenshot,
            cropActions: store.cropActions,
            ocrStateProvider: { id, _ in await store.screenshotOCRState(id: id) }
        ))
    }
}
