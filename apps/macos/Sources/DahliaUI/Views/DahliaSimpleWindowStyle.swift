import AppKit
import SwiftUI

package struct DahliaSimpleWindowStyle: NSViewRepresentable {
    package func makeNSView(context _: Context) -> AttachmentView {
        AttachmentView()
    }

    package func updateNSView(_ nsView: AttachmentView, context _: Context) {
        nsView.configureWindow()
    }

    package static func apply(to window: NSWindow) {
        window.toolbar = nil
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
    }

    @MainActor
    package final class AttachmentView: NSView {
        override package func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureWindow()
        }

        package func configureWindow() {
            guard let window else { return }
            DahliaSimpleWindowStyle.apply(to: window)
        }
    }

    package init() {}
}

package extension View {
    func dahliaSimpleWindowStyle() -> some View {
        ignoresSafeArea(.container, edges: .top)
            .background {
                DahliaSimpleWindowStyle()
            }
            .coordinateSpace(name: DahliaWindowHeaderHelpLayout.windowCoordinateSpaceName)
    }
}
