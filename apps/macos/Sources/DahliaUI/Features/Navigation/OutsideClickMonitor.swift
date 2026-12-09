import AppKit
import SwiftUI

package extension View {
    func dismissOnOutsideClick(perform action: @escaping () -> Void) -> some View {
        background {
            OutsideClickMonitor(onOutsideClick: action)
        }
    }
}

package struct OutsideClickMonitor: NSViewRepresentable {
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
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self, weak view] event in
                guard let self, let view else { return event }
                return handle(event, in: view)
            }
        }

        package func handle(_ event: NSEvent, in view: NSView) -> NSEvent {
            guard event.window === view.window else { return event }

            let location = view.convert(event.locationInWindow, from: nil)
            guard !view.bounds.contains(location) else { return event }

            // Text selection consumes mouse-up; other controls must finish their release action first.
            if event.type == .leftMouseDown {
                guard let contentView = event.window?.contentView,
                      contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)) is NSTextView
                else { return event }
            }

            Task { @MainActor [weak self] in
                self?.onOutsideClick()
            }
            return event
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
