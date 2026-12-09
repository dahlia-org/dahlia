import DahliaFoundation
import Foundation

package extension AgentAutoReviewSettings {
    /// Bundled in `PiExtension/pi-auto-review`. Dahlia imports only its `review()`; Pi loads no package extension.
    static func entryURL(resources: ResourceLocator) throws -> URL {
        try PiBundle.resourceURL("pi-auto-review/index.ts", resources: resources)
    }

}
