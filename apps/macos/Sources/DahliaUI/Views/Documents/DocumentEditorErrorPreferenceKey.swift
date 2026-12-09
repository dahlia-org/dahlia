import SwiftUI

package struct DocumentEditorErrorPreferenceKey: PreferenceKey {
    package static let defaultValue = ""

    package static func reduce(value: inout String, nextValue: () -> String) {
        let next = nextValue()
        if !next.isEmpty { value = next }
    }

    package init() {}
}
