import DahliaFoundation
import SwiftUI

package struct MCPJSONSampleView: View {
    package let sample: String
    package let isCopied: Bool
    package let onCopy: (String) -> Void

    package var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(sample)
                .font(.dahliaBody.monospaced())
                .textSelection(.enabled)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 16) {
                Spacer()
                Button(
                    isCopied ? L10n.copied : L10n.copyMCPJSON,
                    systemImage: isCopied ? "checkmark" : "doc.on.doc",
                    action: copy
                )
                .buttonStyle(.dahlia(.primary))
                .font(.dahliaBody.weight(.semibold))
            }
        }
    }

    private func copy() {
        onCopy(sample)
    }

}
