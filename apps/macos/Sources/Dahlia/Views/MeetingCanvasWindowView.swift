import DahliaRuntimeSupport
import GRDB
import SwiftUI

struct MeetingCanvasWindowView: View {
    /// The Canvas viewport is a native-size 16:9 slide; the header is additional window content.
    static let defaultSize = CGSize(
        width: CanvasWebSurface.pageWidth,
        height: CanvasWebSurface.pageWidth * 9 / 16 + DahliaDesign.windowHeaderHeight + 1
    )

    let meetingID: UUID
    let dbQueue: (any DatabaseWriter)?
    @StateObject private var model = MeetingCanvasModel()

    var body: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                Text(model.meetingName ?? L10n.canvas)
                    .font(.dahliaHeadline)
                    .lineLimit(1)
                if model.meetingName != nil {
                    Text(L10n.canvas).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(L10n.copyCanvasLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MeetingCanvasLink.url(meetingID: meetingID).absoluteString, forType: .string)
                }
                .labelStyle(.iconOnly)
                .help(L10n.copyCanvasLink)
            }
            Divider()
                .frame(height: 1)
            if let canvas = model.canvas {
                CanvasWebSurface(
                    contentID: meetingID,
                    canvas: canvas
                )
            } else if model.isLoaded {
                ContentUnavailableView(L10n.canvasUnavailable, systemImage: "rectangle.on.rectangle.slash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 420, minHeight: 300)
        .navigationTitle(model.meetingName.map { "\($0) — \(L10n.canvas)" } ?? L10n.canvas)
        .task(id: dbQueue != nil) {
            model.show(meetingID: meetingID, dbQueue: dbQueue)
        }
    }
}
