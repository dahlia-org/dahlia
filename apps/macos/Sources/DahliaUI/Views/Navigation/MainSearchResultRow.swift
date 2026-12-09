import DahliaFoundation
import SwiftUI

package struct MainSearchResultRow: View {
    package let title: String
    package var inlineDetail: String?
    package var projectBadge: String?
    package var projectTint: Color?
    package var dateText: String?
    package var shortcutNumber: Int?
    package var leadingProjectAppearance: ProjectAppearance?
    package let isSelected: Bool
    package let action: () -> Void

    @State private var isHovered = false

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let leadingProjectAppearance {
                    ProjectAppearanceIcon(appearance: leadingProjectAppearance)
                }

                Text(title)
                    .lineLimit(1)

                if let inlineDetail, !inlineDetail.isEmpty {
                    Text(inlineDetail)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .lineLimit(1)
                }

                if let projectBadge, !projectBadge.isEmpty {
                    Text(projectBadge)
                        .font(.dahliaSecondary)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .lineLimit(1)
                        .dahliaChipSurface(tint: projectTint)
                        .layoutPriority(1)
                }

                Spacer(minLength: 8)

                if let dateText {
                    Text(dateText)
                        .font(.dahliaSecondary)
                        .monospacedDigit()
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .fixedSize()
                }

                if dateText != nil {
                    Text(shortcutNumber.map { "⌘\($0)" } ?? "⌘9")
                        .font(.dahliaSecondary)
                        .monospaced()
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .opacity(shortcutNumber == nil ? 0 : 1)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(.rect)
            .background(
                backgroundColor,
                in: .rect(corners: .concentric(
                    minimum: .fixed(MainSearchDesign.rowCornerRadius)
                ))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        isSelected || isHovered ? DahliaDesign.contentHighlightColor : .clear
    }

    package init(
        title: String,
        inlineDetail: String? = nil,
        projectBadge: String? = nil,
        projectTint: Color? = nil,
        dateText: String? = nil,
        shortcutNumber: Int? = nil,
        leadingProjectAppearance: ProjectAppearance? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.inlineDetail = inlineDetail
        self.projectBadge = projectBadge
        self.projectTint = projectTint
        self.dateText = dateText
        self.shortcutNumber = shortcutNumber
        self.leadingProjectAppearance = leadingProjectAppearance
        self.isSelected = isSelected
        self.action = action
    }
}
