import DahliaAI
import DahliaFoundation
import SwiftUI

package struct ChatAttachmentImage: View {
    package let attachment: ChatImageAttachment
    package let size: CGFloat

    @Environment(\.screenshotImageLoader) private var imageLoaderService
    @State private var imageLoader = ScreenshotImageLoadModel()

    package var body: some View {
        Group {
            switch imageLoader.state {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.small)
            case let .loaded(image):
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            case .failed:
                Image(systemName: "photo.badge.exclamationmark")
                    .dahliaFixedSymbol()
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
            }
        }
        .frame(width: size, height: size)
        .background(.quaternary)
        .clipShape(.rect(cornerRadius: DahliaDesign.Media.cornerRadius))
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .task(id: attachment.id) {
            await imageLoader.load(
                using: imageLoaderService,
                screenshotID: attachment.id,
                data: attachment.data,
                maxPixelSize: Int(size * 2)
            )
        }
        .onDisappear(perform: imageLoader.unload)
    }

    private var accessibilityLabel: String {
        if case .failed = imageLoader.state {
            L10n.chatImageUnavailable
        } else {
            L10n.chatAttachedImage
        }
    }

}
