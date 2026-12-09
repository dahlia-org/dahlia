import DahliaDomain
import DahliaFoundation
import DahliaWebSupport
import SwiftUI

package extension CanvasWebSurface {
    init(contentID: UUID, canvas: MeetingCanvas) {
        self.init(contentID: contentID, canvas: canvas, resourceURL: Bundle.appModule.url(forResource: "canvas-surface", withExtension: "html"))
    }
}

package extension SlidesWebSurface {
    init(contentID: UUID, deck: SlidesDeck, onPage: @escaping (Int, Int) -> Void = { _, _ in }) {
        self.init(
            contentID: contentID, deck: deck,
            resourceURL: Bundle.appModule.url(forResource: "slides-surface", withExtension: "html"),
            schemeHandler: { SlidesFileSchemeHandler(directory: $0) }, onPage: onPage
        )
    }
}

package extension DocumentWebEditor {
    init(
        checkpoint: String,
        receivedUpdate: String,
        receivedVector: String,
        editable: Bool,
        onUpdate: @escaping @MainActor (String, String?) -> Void,
        onError: @escaping @MainActor (String) -> Void,
        onFocus: @escaping @MainActor (Bool) -> Void,
        onAttachFlush: @escaping @MainActor (@escaping @MainActor () async throws -> Void) -> Void,
        onProcessTermination: @escaping @MainActor () async -> Void = {},
        onHeight: (@MainActor (CGFloat) -> Void)? = nil
    ) {
        self.init(
            resourceURL: Bundle.appModule.url(forResource: "document-editor", withExtension: "html"),
            checkpoint: checkpoint, receivedUpdate: receivedUpdate, receivedVector: receivedVector, editable: editable,
            onUpdate: onUpdate, onError: onError, onFocus: onFocus, onAttachFlush: onAttachFlush,
            onProcessTermination: onProcessTermination, onHeight: onHeight
        )
    }
}
