import AppKit
import SwiftUI

package struct SheetOutsideClickMonitor: NSViewRepresentable {
    package let onOutsideClick: () -> Void

    package func makeCoordinator() -> Coordinator {
        Coordinator(onOutsideClick: onOutsideClick)
    }

    package func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.startMonitoring(view: view)
        return view
    }

    package func updateNSView(_: NSView, context: Context) {
        context.coordinator.onOutsideClick = onOutsideClick
    }

    package static func dismantleNSView(_: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    @MainActor
    package final class Coordinator {
        package var onOutsideClick: () -> Void

        private var eventMonitor: Any?

        package init(onOutsideClick: @escaping () -> Void) {
            self.onOutsideClick = onOutsideClick
        }

        package func startMonitoring(view: NSView) {
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self, weak view] event in
                guard let self, let view else { return event }
                return handle(event, in: view)
            }
        }

        package func handle(_ event: NSEvent, in view: NSView) -> NSEvent? {
            guard let sheetWindow = view.window,
                  event.window === sheetWindow.sheetParent else {
                return event
            }

            onOutsideClick()
            return nil
        }

        package func stopMonitoring() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    package init(onOutsideClick: @escaping () -> Void) {
        self.onOutsideClick = onOutsideClick
    }
}
