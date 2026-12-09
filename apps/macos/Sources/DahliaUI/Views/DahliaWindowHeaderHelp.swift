import SwiftUI

package struct DahliaWindowHeaderHelp: View {
    package let label: String
    package let shortcut: String?

    package var body: some View {
        HStack(spacing: 8) {
            Text(label)

            if let shortcut {
                Text(shortcut)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.12), in: Capsule())
            }
        }
        .font(.dahliaSecondary)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.88), in: .rect(cornerRadius: DahliaDesign.HoverHelp.cornerRadius))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

}
