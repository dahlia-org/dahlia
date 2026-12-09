import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The Workspace's landing page: the most recently updated meetings, artifacts, and projects, each linking to its list.
package struct WorkspaceHomeView: View {
    package static let recentCount = 5

    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    package let workspaceName: String
    package let workspaceID: UUID?
    package let meetingStore: WorkspaceReadStore?
    package let artifactStore: ArtifactPresentationStore?
    package let projects: [ProjectOverviewItem]
    package let canEdit: Bool
    package let appearanceForProject: (UUID) -> ProjectAppearance
    package let onOpenMeeting: (UUID) -> Void
    package let onOpenProject: (UUID) -> Void
    package let onShowProjects: () -> Void
    /// Nil while the artifacts beta is off, which hides the artifacts section.
    package let onShowArtifacts: (() -> Void)?

    @State private var meetings = RecentMeetingsModel()
    @State private var artifacts = SlidesListModel()
    @State private var pendingDeletion: SlidesListModel.Item?

    package var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text(workspaceName)
                    .font(.dahliaTitle)
                    .accessibilityAddTraits(.isHeader)

                section(L10n.recentMeetings, isEmpty: meetings.items.isEmpty, emptyText: L10n.noMeetingsYet) {
                    ForEach(meetings.items) { meeting in
                        WorkspaceHomeRow(
                            title: meeting.name.isEmpty ? L10n.untitledMeeting : meeting.name,
                            date: meeting.updatedAt,
                            icon: { Image(systemName: "doc.text") },
                            action: { onOpenMeeting(meeting.id) }
                        )
                        Divider()
                    }
                }

                if let onShowArtifacts {
                    section(
                        L10n.recentArtifacts,
                        isEmpty: artifacts.items.isEmpty,
                        emptyText: L10n.noArtifactsDescription,
                        showAll: onShowArtifacts
                    ) {
                        ForEach(artifacts.items.prefix(Self.recentCount)) { item in
                            ArtifactRow(item: item, canEdit: canEdit) { pendingDeletion = item }
                            Divider()
                        }
                    }
                }

                let recentProjects = ProjectCatalogView.projects(projects, matching: "").prefix(Self.recentCount)
                section(L10n.projects, isEmpty: recentProjects.isEmpty, emptyText: L10n.noProjectsYet, showAll: onShowProjects) {
                    ForEach(recentProjects) { project in
                        WorkspaceHomeRow(
                            title: project.projectName,
                            date: project.latestMeetingDate ?? project.createdAt,
                            icon: { ProjectAppearanceIcon(appearance: appearanceForProject(project.projectId)) },
                            action: { onOpenProject(project.projectId) }
                        )
                        Divider()
                    }
                }
            }
            .padding(.top, DahliaDesign.detailTopPadding)
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
            .frame(maxWidth: mainContentWidth.maxWidth, alignment: .topLeading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .task(id: workspaceID) {
            meetings.show(workspaceID: workspaceID, store: meetingStore)
            artifacts.show(workspaceID: workspaceID, store: artifactStore)
        }
        .artifactDeletionConfirmation($pendingDeletion) { item in
            Task { try? await artifacts.delete(item.id) }
        }
    }

    private func section(
        _ title: String, isEmpty: Bool, emptyText: String, showAll: (() -> Void)? = nil, @ViewBuilder rows: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.dahliaTitle3)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let showAll {
                    Button(L10n.showAll, action: showAll)
                        .buttonStyle(.link)
                }
            }
            Divider()
            if isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
            } else {
                VStack(spacing: 0, content: rows)
            }
        }
    }

}

private struct WorkspaceHomeRow<Icon: View>: View {
    package let title: String
    package let date: Date
    @ViewBuilder let icon: () -> Icon
    package let action: () -> Void

    @State private var isHovered = false

    package var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Label {
                    Text(title)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    icon()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(date, format: .relative(presentation: .numeric, unitsStyle: .wide))
                    .foregroundStyle(.secondary)
                    .frame(width: 120, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .contentShape(.rect)
            .background(isHovered ? DahliaDesign.contentHighlightColor : .clear)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }

}
