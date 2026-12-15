import DahliaDomain
import DahliaFoundation
import DahliaWebSupport
import SwiftUI

package extension CanvasWebSurface {
    init(resources: ResourceLocator, contentID: UUID, canvas: MeetingCanvas) {
        self.init(
            contentID: contentID,
            canvas: canvas,
            resourceURL: resources.url(forResource: "canvas-surface", withExtension: "html"),
            schemeHandler: { SlidesFileSchemeHandler(directory: $0) }
        )
    }
}

package extension SlidesWebSurface {
    init(resources: ResourceLocator, contentID: UUID, deck: SlidesDeck, onPage: @escaping (Int, Int) -> Void = { _, _ in }) {
        self.init(
            contentID: contentID, deck: deck,
            resourceURL: resources.url(forResource: "slides-surface", withExtension: "html"),
            schemeHandler: { SlidesFileSchemeHandler(directory: $0) }, onPage: onPage
        )
    }
}

package extension DocumentWebEditor {
    init(
        resources: ResourceLocator,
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
            resourceURL: resources.url(forResource: "document-editor", withExtension: "html"),
            checkpoint: checkpoint, receivedUpdate: receivedUpdate, receivedVector: receivedVector, editable: editable,
            onUpdate: onUpdate, onError: onError, onFocus: onFocus, onAttachFlush: onAttachFlush,
            onProcessTermination: onProcessTermination, onHeight: onHeight
        )
    }
}
