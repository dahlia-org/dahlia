import DahliaFoundation
import Foundation

private final class TestResourceBundleMarker: NSObject {}

extension ResourceLocator {
    /// Library fixtures use SwiftPM's built resources without importing executable composition.
    static let testApplication = ResourceLocator(bundle: {
        var directory = Bundle(for: TestResourceBundleMarker.self).bundleURL.deletingLastPathComponent()
        while directory.path != "/" {
            if let bundle = Bundle(url: directory.appending(path: "Dahlia_Dahlia.bundle")) { return bundle }
            directory.deleteLastPathComponent()
        }
        preconditionFailure("Build the Dahlia resource bundle before running library tests")
    }())

    static func testFixtureURL(_ name: String) -> URL {
        URL(filePath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "DahliaTests/Fixtures/\(name)")
    }
}
