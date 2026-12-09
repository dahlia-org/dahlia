import AppKit
import Observation

@MainActor
@Observable
package final class DahliaWindowHeaderHelpTimeline {

    fileprivate var lastDismissalInstant: ContinuousClock.Instant?
    fileprivate var visibleHelpIDs: Set<UUID> = []

    fileprivate func shouldPresentImmediately(
        at instant: ContinuousClock.Instant,
        within immediateSwitchWindow: Duration
    ) -> Bool {
        guard visibleHelpIDs.isEmpty else { return true }
        guard let lastDismissalInstant else { return false }
        return lastDismissalInstant.duration(to: instant) <= immediateSwitchWindow
    }

    package init() {}
}

@MainActor
@Observable
package final class DahliaWindowHeaderHelpController {
    package private(set) var visibleHelpID: UUID?
    package private(set) var windowBounds: CGRect = .zero
    package private(set) var helpLabel = ""
    package private(set) var helpShortcut: String?
    package private(set) var helpButtonFrame: CGRect = .zero
    package private(set) var helpPlacesBelow = false

    @ObservationIgnored private let displayDelay: Duration
    @ObservationIgnored private let immediateSwitchWindow: Duration
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let sleep: (Duration) async throws -> Void
    @ObservationIgnored private var timeline: DahliaWindowHeaderHelpTimeline
    @ObservationIgnored private var hoveredHelpID: UUID?
    @ObservationIgnored private var pendingPresentationTask: Task<Void, Never>?
    @ObservationIgnored private let monitorInteractions: @MainActor (@escaping @MainActor () -> Void) -> (() -> Void)
    @ObservationIgnored private var cancelInteractionMonitor: (() -> Void)?

    package init(
        displayDelay: Duration = .milliseconds(700),
        immediateSwitchWindow: Duration = .milliseconds(700),
        now: @escaping () -> ContinuousClock.Instant = { .now },
        sleep: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        timeline: DahliaWindowHeaderHelpTimeline = DahliaWindowHeaderHelpTimeline(),
        monitorInteractions: @escaping @MainActor (@escaping @MainActor () -> Void)
            -> (() -> Void) = { DahliaWindowHeaderHelpController.monitorInteractions($0) }
    ) {
        self.displayDelay = displayDelay
        self.immediateSwitchWindow = immediateSwitchWindow
        self.now = now
        self.sleep = sleep
        self.timeline = timeline
        self.monitorInteractions = monitorInteractions
    }

    isolated deinit {
        cancelInteractionMonitor?()
    }

    private static func monitorInteractions(_ dismiss: @escaping @MainActor () -> Void) -> () -> Void {
        // Native menus consume clicks before SwiftUI tap gestures can dismiss the help.
        let monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { event in
            dismiss()
            return event
        }
        return { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    package func hoverBegan(timeline: DahliaWindowHeaderHelpTimeline? = nil, for id: UUID) {
        if let timeline, timeline !== self.timeline {
            dismissAll()
            self.timeline = timeline
        }
        hoveredHelpID = id
        pendingPresentationTask?.cancel()
        if cancelInteractionMonitor == nil {
            cancelInteractionMonitor = monitorInteractions { [weak self] in self?.dismissAll() }
        }

        let currentInstant = now()
        if self.timeline.shouldPresentImmediately(
            at: currentInstant,
            within: immediateSwitchWindow
        ) {
            presentHelp(for: id)
            return
        }

        pendingPresentationTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await sleep(displayDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, hoveredHelpID == id else { return }
            presentHelp(for: id)
        }
    }

    package func hoverBegan(
        timeline: DahliaWindowHeaderHelpTimeline? = nil,
        for id: UUID,
        label: String,
        shortcut: String?,
        buttonFrame: CGRect,
        placesBelow: Bool = false
    ) {
        helpLabel = label
        helpShortcut = shortcut
        helpButtonFrame = buttonFrame
        helpPlacesBelow = placesBelow
        hoverBegan(timeline: timeline, for: id)
    }

    package func updateWindowBounds(_ bounds: CGRect) {
        windowBounds = bounds
    }

    package func dismissAll() {
        hoveredHelpID = nil
        pendingPresentationTask?.cancel()
        pendingPresentationTask = nil
        cancelInteractionMonitor?()
        cancelInteractionMonitor = nil
        dismissVisibleHelp()
    }

    package func hoverEnded(for id: UUID) {
        guard hoveredHelpID == id else { return }
        dismissAll()
    }

    private func presentHelp(for id: UUID) {
        pendingPresentationTask = nil
        if let visibleHelpID {
            timeline.visibleHelpIDs.remove(visibleHelpID)
        }
        visibleHelpID = id
        timeline.visibleHelpIDs.insert(id)
    }

    private func dismissVisibleHelp() {
        guard let visibleHelpID else { return }
        timeline.visibleHelpIDs.remove(visibleHelpID)
        self.visibleHelpID = nil
        timeline.lastDismissalInstant = now()
    }
}
