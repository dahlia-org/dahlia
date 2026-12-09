import SwiftUI

package struct MainSidebarNavigationLabel: View {
    package let title: String
    package let systemImage: String
    package var badgeCount = 0
    package var badgeText: String?
    package var isSelected = false

    package var body: some View {
        HStack {
            Label(title, systemImage: systemImage)

            Spacer(minLength: 8)

            if badgeCount > 0 {
                Text(badgeCount, format: .number)
                    .font(.dahliaSecondary)
                    .monospacedDigit()
                    .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }

            if let badgeText {
                Text(badgeText)
                    .font(.dahliaSecondary.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }
        }
        .font(.dahliaBody)
        .foregroundStyle(DahliaDesign.sidebarPrimaryTextColor)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .contentShape(Rectangle())
        .modifier(SidebarNavigationRowModifier(isSelected: isSelected))
    }

}
