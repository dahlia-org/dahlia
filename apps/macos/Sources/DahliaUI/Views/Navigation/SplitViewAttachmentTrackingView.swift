import AppKit

@MainActor
package final class SplitViewAttachmentTrackingView: NSView {
    package var onAttachmentChange: ((SplitViewAttachmentTrackingView) -> Void)?

    private var attachmentTask: Task<Void, Never>?

    override package func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleAttachmentUpdate()
    }

    override package func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleAttachmentUpdate()
    }

    package func scheduleAttachmentUpdate() {
        attachmentTask?.cancel()
        attachmentTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            onAttachmentChange?(self)
        }
    }

    package func invalidate() {
        attachmentTask?.cancel()
        attachmentTask = nil
        onAttachmentChange = nil
    }

    deinit {
        attachmentTask?.cancel()
    }
}
