import DahliaFoundation
import SwiftUI

package struct MCPReRegistrationHelpView: View {
    package let removalCommand: String
    package let isCopied: Bool
    package let onCopy: () -> Void

    package var body: some View {
        VStack(alignment: .leading) {
            Text(L10n.mcpReRegistrationHelp)
                .font(.dahliaHeadline)

            Text(L10n.mcpReRegistrationHelpDescription)
                .foregroundStyle(DahliaDesign.secondaryTextColor)

            Text(removalCommand)
                .font(.dahliaBody.monospaced())
                .textSelection(.enabled)

            Button(
                isCopied ? L10n.copied : L10n.copyRemoveCommand,
                systemImage: isCopied ? "checkmark" : "doc.on.doc",
                action: onCopy
            )
            .buttonStyle(.dahlia())
        }
        .padding()
    }

}
