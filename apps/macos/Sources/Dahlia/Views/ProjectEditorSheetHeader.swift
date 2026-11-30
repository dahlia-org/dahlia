import SwiftUI

struct ProjectEditorSheetHeader: View {
    let title: String
    let isDisabled: Bool
    let onClose: () -> Void
    var closeShortcut: KeyboardShortcut?

    var body: some View {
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
