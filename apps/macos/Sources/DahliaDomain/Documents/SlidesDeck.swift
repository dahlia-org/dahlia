import DahliaFoundation
import Foundation

/// One slides artifact as the window shows it: a projection of its SQLite rows.
package struct SlidesDeck: Equatable, Sendable {
    package struct Page: Equatable, Sendable {
        package let id: UUID
        /// Changes only with the body, so the view redraws just the pages whose revision changed.
        package let revision: Int
        package let body: JSONValue
        package init(id: UUID, revision: Int, body: JSONValue) {
            self.id = id
            self.revision = revision
            self.body = body
        }
    }

    package let title: String
    /// `theme` and `authorNotes`.
    package let header: JSONValue
    package let pages: [Page]
    package init(title: String, header: JSONValue, pages: [Page]) {
        self.title = title
        self.header = header
        self.pages = pages
    }
}
