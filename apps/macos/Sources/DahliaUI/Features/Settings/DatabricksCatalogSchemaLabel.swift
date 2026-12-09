import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI

package struct DatabricksCatalogSchemaLabel: View {
    package let connectionID: UUID
    package let repository: ProviderAccountSettingsStore?
    @State private var value: DatabricksCatalogSchema?
    @State private var isLoaded = false
    @State private var errorMessage: String?
    @State private var revision = 0

    package var body: some View {
        Group {
            if let errorMessage {
                SettingsStatusMessage(text: errorMessage, systemImage: "exclamationmark.triangle", tint: .orange)
            } else if isLoaded {
                Text(value.map { L10n.databricksCatalogSchemaValue($0.description) } ?? L10n.databricksCatalogSchemaUnset)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: revision) {
            do {
                let value = try await DatabricksCatalogSchema.load(connectionID: connectionID, repository: repository)
                try Task.checkCancellation()
                self.value = value
                isLoaded = true
                errorMessage = nil
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
        .task(id: connectionID) {
            guard let repository else { return }
            for await change in repository.changes.events() where change.accountID == connectionID {
                revision += 1
            }
        }
    }

}
