import DahliaFoundation
import Foundation

/// The helper shares the containing app's resources; SwiftPM places them beside the helper.
enum MCPApplicationResources {
    static let locator: ResourceLocator = {
        guard let directory = Bundle.main.executableURL?.deletingLastPathComponent() else { return .unavailable }
        let roots = [directory.deletingLastPathComponent().appending(path: "Resources"), directory]
        for root in roots {
            if let bundle = Bundle(url: root.appending(path: "Dahlia_Dahlia.bundle")) { return ResourceLocator(bundle: bundle) }
        }
        return .unavailable
    }()
}
