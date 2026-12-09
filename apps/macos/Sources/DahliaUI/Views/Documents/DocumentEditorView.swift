import DahliaDomain
import DahliaFoundation
import SwiftUI
import WebKit

package struct DocumentEditorView: View {
    @Environment(\.resourceLocator) private var resources
    @State private var contentHeight: CGFloat = 280
    @State private var model: DocumentEditorModel
    package let editable: Bool

    package init(
        persistence: DocumentPersistence,
        meetingID: UUID?,
        orphan: DocumentPersistence.OrphanContext?,
        editable: Bool,
        resolveMeeting: @escaping @MainActor () async -> UUID?
    ) {
        _model = State(initialValue: DocumentEditorModel(
            persistence: persistence,
            meetingID: meetingID,
            orphan: orphan,
            resolveMeeting: resolveMeeting
        ))
        self.editable = editable
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.legacyText.isEmpty {
                DisclosureGroup(L10n.documentPrivateLegacy) {
                    Text(model.legacyText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.dahliaBody)
            }
            if model.needsEditorRecovery {
                Button(L10n.retry) { Task { await model.recoverEditor() } }
                    .disabled(model.isRecoveringEditor)
            }
            if model.ready {
                DocumentWebEditor(
                    resources: resources,
                    checkpoint: model.checkpoint,
                    receivedUpdate: model.receivedUpdate,
                    receivedVector: model.receivedVector,
                    editable: editable,
                    onUpdate: model.accept,
                    onError: { model.error = $0 == "document_too_large" ? L10n.documentTooLarge : L10n.documentSaveFailed },
                    onFocus: { model.focused = $0 && editable },
                    onAttachFlush: { model.flushEditor = $0 },
                    onProcessTermination: { await model.recoverEditor() },
                    onHeight: { contentHeight = $0 }
                )
                .id(model.editorGeneration)
                .frame(height: contentHeight)
                // The page draws its own side insets so the block handle fits in the gutter.
                .padding(.horizontal, -DahliaDesign.tabContentInset)
            } else if model.error.isEmpty {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preference(key: DocumentEditorErrorPreferenceKey.self, value: model.error)
        .task { await model.load() }
        .onDisappear { model.stop() }
    }
}
