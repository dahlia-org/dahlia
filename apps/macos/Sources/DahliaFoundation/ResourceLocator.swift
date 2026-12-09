import Foundation

/// Resources supplied by the executable that owns them. Libraries never search for an app bundle.
package struct ResourceLocator: Sendable {
    package let bundle: Bundle?

    package init(bundle: Bundle) { self.bundle = bundle }

    private init() { bundle = nil }

    /// Isolated tests and previews can intentionally omit app resources.
    package static let unavailable = Self()

    package func url(forResource name: String, withExtension extensionName: String? = nil, subdirectory: String? = nil) -> URL? {
        bundle?.url(forResource: name, withExtension: extensionName, subdirectory: subdirectory)
    }
}
