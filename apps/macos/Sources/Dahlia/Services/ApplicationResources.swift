import DahliaFoundation
import Foundation

extension ResourceLocator {
    /// Distribution embeds the same two SwiftPM bundles under Contents/Resources.
    static let application = ResourceLocator(bundle: {
        if let url = Bundle.main.resourceURL?.appending(path: "Dahlia_Dahlia.bundle"),
           let bundle = Bundle(url: url) { return bundle }
        return Bundle.module
    }())
}
