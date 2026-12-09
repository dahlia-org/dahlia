import DahliaFoundation
import SwiftUI

package struct ProjectSidebarHoverCard: View {
    package let project: ProjectOverviewItem
    package let appearance: ProjectAppearance
    package let isPinned: Bool
    package let canEdit: Bool
    package let onOpen: () -> Void
    package let onTogglePin: () -> Void
    package let onEdit: () -> Void

    @State private var isPinHovered = false
    @State private var isEditHovered = false

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onOpen) {
                    HStack(spacing: 8) {
                        ProjectAppearanceIcon(appearance: appearance)

                        Text(project.projectName)
                            .bold()
                            .lineLimit(2)

                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(pinActionLabel, systemImage: pinSystemImage, action: onTogglePin)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .padding(5)
                    .background(
                        isPinHovered ? DahliaDesign.contentHighlightColor : .clear,
                        in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                    )
                    .contentShape(.rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius))
                    .onHover { isPinHovered = $0 }
            }

            Label(meetingCountText, systemImage: "calendar")

            if canEdit {
                Divider()

                Button(L10n.editProject, systemImage: "gearshape", action: onEdit)
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        isEditHovered ? DahliaDesign.contentHighlightColor : .clear,
                        in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                    )
                    .contentShape(.rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius))
                    .onHover { isEditHovered = $0 }
            }
        }
        .dahliaSidebarHoverCard()
    }

    package var meetingCountText: String {
        L10n.meetingCount(project.meetingCount)
    }

    package var pinActionLabel: String {
        isPinned ? L10n.unpinProject : L10n.pinProject
    }

    package var pinSystemImage: String {
        isPinned ? "pin.fill" : "pin"
    }

    package init(
        project: ProjectOverviewItem,
        appearance: ProjectAppearance,
        isPinned: Bool,
        canEdit: Bool,
        onOpen: @escaping () -> Void,
        onTogglePin: @escaping () -> Void,
        onEdit: @escaping () -> Void
    ) {
        self.project = project
        self.appearance = appearance
        self.isPinned = isPinned
        self.canEdit = canEdit
        self.onOpen = onOpen
        self.onTogglePin = onTogglePin
        self.onEdit = onEdit
    }
}
