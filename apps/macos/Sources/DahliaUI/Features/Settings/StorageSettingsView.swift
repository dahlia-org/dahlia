import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Where each storage provider keeps Dahlia's files. Folders and volumes have fixed names, so this page only shows them;
/// the one setting, a Databricks catalog and schema, is offered only while it is missing.
package struct StorageSettingsView: View {
    @Environment(\.resourceLocator) private var resources
    @Environment(MainWindowNavigation.self) private var navigation
    @Environment(WorkspaceAISettingsModel.self) private var workspaceSettings
    @Environment(GoogleProviderAccountsModel.self) private var googleAccounts

    package var body: some View {
        Form {
            Section {
                ForEach(googleAccounts.controllers) { google in
                    StorageLocationRow(
                        title: google.displayName,
                        icon: .googleLogo(resources: resources),
                        accountID: google.id,
                        changes: workspaceSettings.providerAccounts.directory.settingsChanges
                    ) {
                        try await ProviderAccount.google(connectionID: google.id)
                            .storageLocationDescription(
                                repository: workspaceSettings.providerAccounts.settingsStore(),
                                oauth: workspaceSettings.databricksService
                            )
                    }
                }
                ForEach(workspaceSettings.databricksConnections) { connection in
                    StorageLocationRow(
                        title: connection.displayName,
                        icon: .databricksLogo(resources: resources),
                        accountID: connection.id,
                        changes: workspaceSettings.providerAccounts.directory.settingsChanges
                    ) {
                        try await ProviderAccount.databricks(connectionID: connection.id)
                            .storageLocationDescription(
                                repository: workspaceSettings.providerAccounts.settingsStore(),
                                oauth: workspaceSettings.databricksService
                            )
                    } unset: {
                        Button(L10n.databricksCatalogSchemaEdit) {
                            navigation.editDatabricksCatalogSchema(
                                for: connection,
                                oauth: workspaceSettings.databricksService,
                                repository: try? workspaceSettings.providerAccounts.settingsStore()
                            )
                        }
                        .buttonStyle(.dahlia())
                    }
                }
                if googleAccounts.controllers.isEmpty, workspaceSettings.databricksConnections.isEmpty {
                    Text(L10n.storageNoProviders).foregroundStyle(.secondary)
                }
                Button(L10n.manageProviders) { navigation.openSettings(category: .providers) }
                    .buttonStyle(.dahlia())
                if let error = googleAccounts.errorMessage {
                    SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
                }
            } header: {
                Text(L10n.storageLocations).font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.storageLocationChangeDescription)
            }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task { await googleAccounts.activate() }
    }
}

/// One provider and its location. A nil location means the provider still needs a setting, which `unset` offers.
private struct StorageLocationRow<Unset: View>: View {
    package let title: String
    package let icon: Image
    package let accountID: UUID
    package let changes: MainActorEventSource<ProviderAccountSettingsChanged>
    package let load: @MainActor () async throws -> String?
    @ViewBuilder var unset: Unset
    @State private var location: String?
    @State private var isLoaded = false
    @State private var errorMessage: String?
    @State private var revision = 0

    package init(
        title: String,
        icon: Image,
        accountID: UUID,
        changes: MainActorEventSource<ProviderAccountSettingsChanged>,
        load: @escaping @MainActor () async throws -> String?,
        @ViewBuilder unset: () -> Unset = { EmptyView() }
    ) {
        self.title = title
        self.icon = icon
        self.accountID = accountID
        self.changes = changes
        self.load = load
        self.unset = unset()
    }

    package var body: some View {
        LabeledContent {
            if isLoaded, location == nil { unset }
        } label: {
            Label {
                HStack(spacing: 6) {
                    Text(title)
                    // What the location is used for; backups are its only use today.
                    Text(L10n.backups)
                        .font(.dahliaSecondary)
                        .foregroundStyle(.secondary)
                        .dahliaChipSurface()
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.orange)
                } else if let location {
                    Text(location).foregroundStyle(.secondary).textSelection(.enabled)
                } else if !isLoaded {
                    ProgressView().controlSize(.small)
                }
            } icon: {
                icon.resizable().scaledToFit().frame(width: 16, height: 16)
            }
        }
        .task(id: revision) {
            do {
                let value = try await load()
                try Task.checkCancellation()
                location = value
                isLoaded = true
                errorMessage = nil
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
        .task(id: accountID) {
            for await change in changes.events() where change.accountID == accountID {
                revision += 1
            }
        }
    }
}
