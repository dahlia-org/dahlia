import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MeetingCanvasWindowView: View {
    @Environment(\.resourceLocator) private var resources

    package static func initialSize(in visibleSize: CGSize) -> CGSize {
        CGSize(width: (visibleSize.width * 0.9).rounded(), height: (visibleSize.height * 0.9).rounded())
    }

    package let meetingID: UUID
    package let store: MeetingCanvasPresentationStore?
    @State private var model = MeetingCanvasModel()

    private var windowTitle: String {
        model.meetingName.map { "\(L10n.canvasWindow) - \($0)" } ?? L10n.canvasWindow
    }

    package var body: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                Text(windowTitle)
                    .font(.dahliaHeadline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                DahliaWindowHeaderIconButton(label: L10n.copyCanvasLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MeetingCanvasLink.url(meetingID: meetingID).absoluteString, forType: .string)
                }
            }
            Divider()
                .frame(height: 1)
            if let canvas = model.canvas {
                CanvasWebSurface(
                    resources: resources,
                    contentID: meetingID,
                    canvas: canvas
                )
            } else if model.isLoaded {
                ContentUnavailableView(model.readFailed ? L10n.canvasReadFailed : L10n.canvasUnavailable, systemImage: "rectangle.on.rectangle.slash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 420, minHeight: 300)
        .navigationTitle(windowTitle)
        .task(id: store != nil) {
            model.show(meetingID: meetingID, store: store)
        }
    }
}
