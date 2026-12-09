import Foundation

private final class AppResourceBundleMarker: NSObject {}

package extension Bundle {
    /// UI is statically linked into the app or the test bundle; resources keep their app-owned bundle.
    static let appModule: Bundle = {
        let name = "Dahlia_Dahlia.bundle"
        let codeBundle = Bundle(for: AppResourceBundleMarker.self)
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL, codeBundle.resourceURL, codeBundle.bundleURL].compactMap(\.self)
        for root in roots {
            var directory = root
            // SwiftPM's loaded xctest bundle is next to the resources; its launcher can live in Xcode.
            for _ in 0 ..< 5 {
                if let bundle = Bundle(url: directory.appendingPathComponent(name)) { return bundle }
                directory.deleteLastPathComponent()
            }
        }
        preconditionFailure("Missing Dahlia app resource bundle")
    }()
}
