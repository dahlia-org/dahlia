import AppKit
import DahliaFoundation
import SwiftUI

package struct ChatWelcomeHeader: View {
    package let showsIcon: Bool

    package var body: some View {
        VStack(spacing: 18) {
            if showsIcon {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
            }

            Text(L10n.chatWelcomeTitle)
                .font(.dahliaTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(DahliaDesign.primaryTextColor)
                .accessibilityAddTraits(.isHeader)
        }
    }

}
