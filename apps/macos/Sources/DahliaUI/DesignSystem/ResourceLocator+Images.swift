import AppKit
import DahliaFoundation

package extension ResourceLocator {
    @MainActor func image(forResource name: String) -> NSImage? { bundle?.image(forResource: name) }
}
