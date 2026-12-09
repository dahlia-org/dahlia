import DahliaFoundation
import SwiftUI

/// One artifact in a list, styled like a Project catalog row. Clicking opens its window.
package struct ArtifactRow: View {
    package let item: SlidesListModel.Item
    package let canEdit: Bool
    package let onDelete: () -> Void

    @Environment(\.openWindow) private var openWindow
    @State private var isHovered = false

    package var body: some View {
        HStack(spacing: 0) {
            Button { openWindow(id: WindowID.slides, value: item.id) } label: {
                HStack(spacing: 12) {
                    Label {
                        Text(item.title.isEmpty ? L10n.untitledSlides : item.title)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "rectangle.on.rectangle")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(L10n.slidesPageCount(item.pageCount))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 80, alignment: .leading)
                    Text(item.updatedAt, format: .relative(presentation: .numeric, unitsStyle: .wide))
                        .foregroundStyle(.secondary)
                        .frame(width: 120, alignment: .leading)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Menu {
                Button(L10n.open, systemImage: "arrow.up.forward.app") { openWindow(id: WindowID.slides, value: item.id) }
                Button(L10n.copySlidesLink, systemImage: "link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SlidesLink.url(artifactID: item.id).absoluteString, forType: .string)
                }
                if canEdit {
                    Divider()
                    Button(L10n.deleteSlides, systemImage: "trash", role: .destructive, action: onDelete)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .projectCatalogIconHoverHighlight()
                    .frame(width: 40, alignment: .trailing)
                    .padding(.trailing, 12)
                    .padding(.vertical, 16)
                    .contentShape(.rect)
                    .accessibilityLabel(L10n.artifactOptions)
            }
            .labelStyle(.iconOnly)
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .opacity(isHovered ? 1 : 0.72)
        }
        .contentShape(.rect)
        .background(isHovered ? DahliaDesign.contentHighlightColor : .clear)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
    }

}

/// The header above artifact rows, aligned with their columns.
package struct ArtifactListHeader: View {
    package var body: some View {
        HStack(spacing: 12) {
            Text(L10n.name).frame(maxWidth: .infinity, alignment: .leading)
            Text(L10n.pages).frame(width: 80, alignment: .leading)
            Text(L10n.updated).frame(width: 120, alignment: .leading)
            Color.clear.frame(width: 40, height: 1)
        }
        .font(.dahliaSectionHeader)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

package extension View {
    /// Confirms before deleting an artifact; the pages and meeting links go, images in `files` stay.
    func artifactDeletionConfirmation(_ item: Binding<SlidesListModel.Item?>, onDelete: @escaping (SlidesListModel.Item) -> Void) -> some View {
        confirmationDialog(
            L10n.deleteSlidesConfirmation,
            isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: item.wrappedValue
        ) { pending in
            Button(L10n.delete, role: .destructive) { onDelete(pending) }
            Button(L10n.cancel, role: .cancel) {}
        } message: { _ in
            Text(L10n.deleteSlidesWarning)
        }
    }
}
