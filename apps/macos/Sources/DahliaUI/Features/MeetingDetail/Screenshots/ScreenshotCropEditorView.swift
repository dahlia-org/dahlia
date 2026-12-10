import CoreGraphics
import DahliaFoundation
import SwiftUI

/// A separate full-preview editing mode; opening/cancelling it never changes persisted coordinates.
package struct ScreenshotCropEditorView: View {
    package let screenshot: MeetingScreenshotRecord
    package let actions: ScreenshotCropActions
    package let onCancel: () -> Void
    package let onSaved: (MeetingScreenshotRecord) -> Void

    @Environment(\.screenshotImageLoader) private var imageLoader
    @State private var image: CGImage?
    @State private var selection: CGRect
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var loadAttempt = 0

    package init(
        screenshot: MeetingScreenshotRecord,
        actions: ScreenshotCropActions,
        onCancel: @escaping () -> Void,
        onSaved: @escaping (MeetingScreenshotRecord) -> Void
    ) {
        self.screenshot = screenshot
        self.actions = actions
        self.onCancel = onCancel
        self.onSaved = onSaved
        _selection = State(initialValue: ScreenshotCropGeometry.rect(for: screenshot.cropRect))
    }

    package var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(ScreenshotCropL10n.editScreenshotCrop).font(.dahliaHeadline)
                Spacer()
                Button(ScreenshotCropL10n.cropShowEntireImage) { selection = ScreenshotCropGeometry.fullFrame }
                    .disabled(isSaving || image == nil)
            }
            Text(ScreenshotCropL10n.cropDragInstructions).font(.dahliaSecondary).foregroundStyle(.secondary)
            GeometryReader { proxy in
                if let image {
                    let size = ScreenshotOverlayLayout.fittedSize(
                        imageSize: CGSize(width: image.width, height: image.height), availableSize: proxy.size
                    )
                    ScreenshotCropCanvas(image: image, size: size, selection: $selection, isSaving: isSaving)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if errorMessage == nil {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Button(L10n.retry) { errorMessage = nil
                        loadAttempt += 1
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.dahliaSecondary).foregroundStyle(.red)
            }
            HStack {
                Text(ScreenshotCropL10n.cropOriginalPreserved).font(.dahliaSecondary).foregroundStyle(.secondary)
                Spacer()
                if isSaving { ProgressView().controlSize(.small) }
                Button(L10n.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(L10n.save) { Task { await save() } }
                    .buttonStyle(.dahlia(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || image == nil)
            }
        }
        .padding(32)
        .font(.dahliaBody)
        .foregroundStyle(.white)
        .background(Color(white: 0.08).ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .pointerStyle(.default)
        .onAppear { NSCursor.arrow.set() }
        .onDisappear { NSCursor.arrow.set() }
        .task(id: loadAttempt) {
            do {
                let bytes = try await actions.original(screenshot)
                guard !Task.isCancelled else { return }
                // Use the interactive decode lane and a bounded display surface, never a full-resolution layer.
                let loader = imageLoader ?? ScreenshotImageLoader()
                let decoded = await loader.transientImage(data: bytes, maxPixelSize: 2400)
                guard !Task.isCancelled else { return }
                guard let decoded else { throw ScreenshotContentError.unavailable }
                image = decoded
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = L10n.summaryImageUnavailable
            }
        }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        let crop = ScreenshotCropRect(x: selection.minX, y: selection.minY, width: selection.width, height: selection.height)
        do {
            let updated = try await actions.save(screenshot, crop)
            onSaved(updated)
        } catch {
            errorMessage = ScreenshotCropL10n.cropSaveFailed
        }
    }
}
