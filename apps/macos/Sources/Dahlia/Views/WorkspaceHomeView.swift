import GRDB
import SwiftUI

/// The Workspace's landing page: the most recently updated meetings, artifacts, and projects, each linking to its list.
struct WorkspaceHomeView: View {
    static let recentCount = 5

    @AppStorage(ContentWidth.mainUserDefaultsKey) private var mainContentWidth = ContentWidth.mainDefault
    let workspaceName: String
    let workspaceID: UUID?
    let dbQueue: (any DatabaseWriter)?
    let projects: [ProjectOverviewItem]
    let canEdit: Bool
    let appearanceForProject: (UUID) -> ProjectAppearance
    let onOpenMeeting: (UUID) -> Void
    let onOpenProject: (UUID) -> Void
    let onShowProjects: () -> Void
    /// Nil while the artifacts beta is off, which hides the artifacts section.
    let onShowArtifacts: (() -> Void)?

    @StateObject private var meetings = RecentMeetingsModel()
    @StateObject private var artifacts = SlidesListModel()
    @State private var pendingDeletion: SlidesListModel.Item?

    var body: some View {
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
            meetings.show(workspaceID: workspaceID, dbQueue: dbQueue)
            artifacts.show(workspaceID: workspaceID, dbQueue: dbQueue)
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
    let title: String
    let date: Date
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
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

/// The Workspace's most recently updated meetings. Reads off MainActor; only the latest read is applied.
@MainActor
final class RecentMeetingsModel: ObservableObject {
    struct Item: Equatable, Identifiable {
        let id: UUID
        let name: String
        let updatedAt: Date
    }

    @Published private(set) var items: [Item] = []
    private var workspaceID: UUID?
    private var observation: Task<Void, Never>?

    func show(workspaceID: UUID?, dbQueue: (any DatabaseWriter)?) {
        guard workspaceID != self.workspaceID else { return }
        observation?.cancel()
        self.workspaceID = workspaceID
        items = []
        guard let workspaceID, let dbQueue else { return }
        observation = Task { [weak self] in
            let values = ValueObservation.tracking { db in
                try Row.fetchAll(db, sql: """
                SELECT id, name, updatedAt FROM meetings WHERE workspace_id = ? ORDER BY updatedAt DESC, id DESC LIMIT ?
                """, arguments: [workspaceID, WorkspaceHomeView.recentCount]).map {
                    Item(id: $0["id"], name: $0["name"], updatedAt: $0["updatedAt"])
                }
            }
            do {
                for try await items in values.values(in: dbQueue, bufferingPolicy: .bufferingNewest(1)) {
                    guard !Task.isCancelled, self?.workspaceID == workspaceID else { return }
                    self?.items = items
                }
            } catch {
                // The page keeps its last list if observation stops.
            }
        }
    }

    isolated deinit {
        observation?.cancel()
    }
}
