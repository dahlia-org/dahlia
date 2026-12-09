import DahliaAI
import Foundation

package extension AgentAutoReviewSettings {
    /// Bundled in `PiExtension/pi-auto-review`. Dahlia imports only its `review()`; Pi loads no package extension.
    static func entryURL() throws -> URL {
        try PiBundle.resourceURL("pi-auto-review/index.ts")
    }

}
