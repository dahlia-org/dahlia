import SwiftUI

/// The dimming backdrop of every in-window modal. Clicking it runs the modal's cancel path.
package struct DahliaModalBackdrop: View {
    package let action: () -> Void

    package var body: some View {
        Button(action: action) {
            Color.black.opacity(0.16).ignoresSafeArea()
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
    }

}

private struct DahliaModalPreferenceKey: PreferenceKey {
    package static var defaultValue: [AnyView] { [] }

    package static func reduce(value: inout [AnyView], nextValue: () -> [AnyView]) {
        value.append(contentsOf: nextValue())
    }
}

package extension View {
    /// Shows an in-window modal over the whole window, wherever it is declared.
    /// An `.overlay` only covers the view it is attached to, so a backdrop there leaves the rest of the window undimmed.
    /// The modal renders at `dahliaModalHost()`, so it reads that position's environment, not this one's.
    func dahliaModal(@ViewBuilder _ content: () -> some View) -> some View {
        let modal = AnyView(content())
        return transformPreference(DahliaModalPreferenceKey.self) { $0.append(modal) }
    }

    /// Renders the modals declared with `dahliaModal` inside this view. Apply once, at the window root.
    func dahliaModalHost() -> some View {
        overlayPreferenceValue(DahliaModalPreferenceKey.self) { modals in
            ZStack {
                ForEach(modals.indices, id: \.self) { modals[$0] }
            }
        }
    }
}
