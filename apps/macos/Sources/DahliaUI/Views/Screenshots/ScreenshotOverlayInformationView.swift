import CoreGraphics
import DahliaFoundation
import SwiftUI

package struct ScreenshotOverlayInformationView: View {
    package let screenshot: MeetingScreenshotRecord
    package let image: CGImage?
    package let ocrState: ScreenshotOCRState
    package var retry: () -> Void = {}

    package var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.imageInformation)
                    .font(.dahliaHeadline)

                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(L10n.capturedAt) {
                        Text(screenshot.capturedAt.formatted(date: .abbreviated, time: .standard))
                    }
                    LabeledContent(L10n.fileType, value: screenshot.mimeType)
                    LabeledContent(
                        L10n.fileSize,
                        value: (screenshot.contentLength ?? screenshot.imageData?.count ?? 0).formatted(.byteCount(style: .file))
                    )
                    if let image {
                        LabeledContent(L10n.imageDimensions, value: "\(image.width) × \(image.height)")
                    }
                }

                Divider()

                Text(L10n.imageDescription)
                    .font(.dahliaHeadline)
                captionContent

                Divider()

                Text(L10n.detectedText)
                    .font(.dahliaHeadline)
                ocrContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .dahliaCardSurface()
    }

    @ViewBuilder
    private var ocrContent: some View {
        switch ocrState {
        case let .completed(text, _):
            if text.isEmpty {
                Text(L10n.noTextDetected)
                    .foregroundStyle(.secondary)
            } else {
                Text(text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case let .remote(text, _, state):
            remoteContent(text, state: state)
        case .failed:
            Text(L10n.imageAnalysisFailed)
                .foregroundStyle(.secondary)
        case .pending, .processing:
            ProgressView(L10n.analyzingImage)
        }
    }

    @ViewBuilder
    private var captionContent: some View {
        switch ocrState {
        case let .completed(_, caption):
            Text(caption)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case let .remote(_, caption, state):
            remoteContent(caption?.nilIfBlank == nil ? nil : caption, state: state)
        case .failed:
            Text(L10n.imageAnalysisFailed)
                .foregroundStyle(.secondary)
        case .pending, .processing:
            ProgressView(L10n.analyzingImage)
        }
    }

    @ViewBuilder
    private func remoteContent(_ value: String?, state: TextContentAvailability.State) -> some View {
        TextContentStatusView(state: value == nil && state == .ready ? .empty : state, retry: retry)
        if let value {
            Text(value).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}
