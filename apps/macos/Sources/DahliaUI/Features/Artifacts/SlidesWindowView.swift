import DahliaDomain
import DahliaFoundation
import SwiftUI

/// One slides artifact, one page at a time; ← and → turn pages and the page scales with the window.
package struct SlidesWindowView: View {
    @Environment(\.resourceLocator) private var resources

    /// The slide viewport opens at 16:9; the header is additional window content.
    package static let defaultSize: CGSize = {
        let width: CGFloat = 1440
        return CGSize(width: width, height: width * 9 / 16 + DahliaDesign.windowHeaderHeight + 1)
    }()

    package static func initialSize(in visibleSize: CGSize) -> CGSize {
        let header = DahliaDesign.windowHeaderHeight + 1
        let width = min(defaultSize.width, visibleSize.width, (visibleSize.height - header) * 16 / 9)
        return CGSize(width: width, height: width * 9 / 16 + header)
    }

    package let artifactID: UUID
    package let store: ArtifactPresentationStore?
    @State private var model = SlidesArtifactModel()
    /// The shown page (0-based) and the page count; nil until the page reports them or while the deck is empty.
    @State private var page: (index: Int, count: Int)?

    private var windowTitle: String {
        guard let title = model.deck?.title, !title.isEmpty else { return L10n.slidesWindow }
        return "\(L10n.slidesWindow) - \(title)"
    }

    package var body: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                Text(windowTitle)
                    .font(.dahliaHeadline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let page {
                    Text("\(page.index + 1) / \(page.count)")
                        .font(.dahliaSecondary)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                DahliaWindowHeaderIconButton(label: L10n.copySlidesLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SlidesLink.url(artifactID: artifactID).absoluteString, forType: .string)
                }
            }
            Divider()
                .frame(height: 1)
            if let deck = model.deck {
                SlidesWebSurface(resources: resources, contentID: artifactID, deck: deck) { page = $1 == 0 ? nil : ($0, $1) }
            } else if model.isLoaded {
                ContentUnavailableView(L10n.slidesUnavailable, systemImage: "rectangle.on.rectangle.slash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 420, minHeight: 300)
        .navigationTitle(windowTitle)
        .task(id: store != nil) {
            model.show(artifactID: artifactID, store: store)
        }
    }
}
