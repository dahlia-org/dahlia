import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The Workspace's artifacts, newest first, as a page in the main area. A row opens the artifact's window.
package struct ArtifactCatalogView: View {
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    package let workspaceID: UUID?
    package let store: ArtifactPresentationStore?
    package let canEdit: Bool

    @State private var model = SlidesListModel()
    @State private var searchText = ""
    @State private var pendingDeletion: SlidesListModel.Item?

    package var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = model.items.filter { query.isEmpty || $0.title.localizedStandardContains(query) }

        VStack(alignment: .leading, spacing: 24) {
            Text(L10n.artifacts)
                .font(.dahliaTitle)
                .accessibilityAddTraits(.isHeader)

            TextField(L10n.searchArtifacts, text: $searchText)
                .textFieldStyle(.roundedBorder)

            if model.items.isEmpty {
                ContentUnavailableView {
                    Label(L10n.noArtifactsYet, systemImage: "rectangle.on.rectangle")
                } description: {
                    Text(L10n.noArtifactsDescription)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visible.isEmpty {
                ContentUnavailableView {
                    Label(L10n.noArtifactsMatchFilter, systemImage: "magnifyingglass")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ArtifactListHeader()
                    Divider()
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visible) { item in
                                ArtifactRow(item: item, canEdit: canEdit) { pendingDeletion = item }
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .padding(.top, DahliaDesign.detailTopPadding)
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: mainContentWidth.maxWidth, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
        .task(id: workspaceID) { model.show(workspaceID: workspaceID, store: store) }
        .artifactDeletionConfirmation($pendingDeletion) { item in
            Task { try? await model.delete(item.id) }
        }
    }

}
