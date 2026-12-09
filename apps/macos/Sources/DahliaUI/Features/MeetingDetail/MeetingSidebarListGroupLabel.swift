import DahliaFoundation
import SwiftUI

package struct MeetingSidebarListGroupLabel: View {
    package let title: String
    package let isExpanded: Bool
    package let onToggleExpansion: () -> Void

    @State private var isHovered = false

    package var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggleExpansion) {
                HStack(spacing: 5) {
                    Text(title)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.dahliaSecondary)
                        .opacity(!isExpanded || isHovered ? 1 : 0)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(isExpanded ? L10n.collapse : L10n.expand)
        }
        .font(.dahliaSectionHeader)
        .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
        .listRowSeparator(.hidden)
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .padding(.vertical, DahliaDesign.sidebarRowVerticalPadding)
    }

}
