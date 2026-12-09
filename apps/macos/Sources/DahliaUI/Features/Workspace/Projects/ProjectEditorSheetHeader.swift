import DahliaFoundation
import SwiftUI

package struct ProjectEditorSheetHeader: View {
    package let title: String
    package let isDisabled: Bool
    package let onClose: () -> Void
    package var closeShortcut: KeyboardShortcut?

    package var body: some View {
        HStack {
            Text(title)
                .font(.dahliaTitle3)
                .bold()
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12)

            Button(L10n.close, systemImage: "xmark", action: onClose)
                .labelStyle(.iconOnly)
                .dahliaFixedSymbol()
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .keyboardShortcut(closeShortcut)
                .help(L10n.close)
        }
    }

}
