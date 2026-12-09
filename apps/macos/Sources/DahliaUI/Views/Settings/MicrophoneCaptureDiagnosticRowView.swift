import SwiftUI

package struct MicrophoneCaptureDiagnosticRowView: View {
    package let title: String
    package let timestamp: String
    package let details: String

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                Spacer()
                Text(timestamp)
                    .font(.dahliaSecondary.monospaced())
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
            }

            Text(details)
                .font(.dahliaSecondary.monospaced())
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

}
