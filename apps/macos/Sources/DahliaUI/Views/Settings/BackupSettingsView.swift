import AppKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import SwiftUI
import UniformTypeIdentifiers

package enum BackupFileFormat {
    package static let pathExtension = BackupArchive.pathExtension
    package static let contentType = UTType(filenameExtension: pathExtension) ?? .data
}

package struct BackupSettingsView: View {
    @Environment(GoogleProviderAccountsModel.self) private var googleAccounts
    @Environment(MainWindowNavigation.self) private var navigation
    @State private var storage: BackupStorageModel
    @State private var pendingDeleteStorageFile: ProviderStorageFile?
    @State private var googleConsent = GoogleOAuthConsentState()
    @State private var model: BackupSettingsViewModel
    @State private var pendingDeleteGeneration: BackupGeneration?

    private let isAvailable: Bool
    private let onShowUnprocessedRecordings: (UUID) -> Void
    @Bindable private var captionViewModel: RecordingStore
    @Environment(AppSettings.self) private var settings

    package init(
        context: BackupSettingsContext,
        captionViewModel: RecordingStore,
        onShowUnprocessedRecordings: @escaping (UUID) -> Void
    ) {
        self.isAvailable = context.isAvailable
        _storage = State(initialValue: context.storage)
        self.onShowUnprocessedRecordings = onShowUnprocessedRecordings
        _captionViewModel = Bindable(wrappedValue: captionViewModel)
        _model = State(initialValue: context.model)
    }

    package var body: some View {
        Form {
            storageSection

            if storage.destination != nil {
                remoteBackupsSection
            } else {
                localBackupsSection
            }
        }
        .onDisappear {
            navigation.dismissSettingsModal()
            storage.cancel()
            model.dismissRestore()
        }
        .onChange(of: storage.destination) { _, _ in model.dismissRestore() }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task {
            await storage.reloadOptions()
            await storage.refresh()
        }
        .dahliaModal {
            if let disclosure = googleConsent.pendingDisclosure {
                ZStack {
                    DahliaModalBackdrop(action: closeGoogleConsent)
                    GoogleOAuthConsentSheet(disclosure: disclosure, onClose: closeGoogleConsent) { googleConsent.grantConsent() }
                        .frame(width: 520, height: 600)
                        .dahliaModalSurface()
                }
            }
        }
        .task {
            model.selectedWorkspaceIds = Set([settings.currentWorkspace?.id].compactMap(\.self))
            while !Task.isCancelled {
                if !model.isBusy {
                    await model.refresh()
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .confirmationDialog(
            L10n.deleteBackupConfirmation,
            isPresented: Binding(
                get: { pendingDeleteGeneration != nil },
                set: { if !$0 { pendingDeleteGeneration = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.deleteBackup, role: .destructive) {
                guard let generation = pendingDeleteGeneration else { return }
                pendingDeleteGeneration = nil
                Task { await model.deleteBackup(generation) }
            }
            Button(L10n.cancel, role: .cancel) { pendingDeleteGeneration = nil }
        } message: {
            Text(L10n.deleteBackupDescription)
        }
        .confirmationDialog(
            L10n.backupStorageDeleteConfirmation,
            isPresented: Binding(
                get: { pendingDeleteStorageFile != nil },
                set: { if !$0 { pendingDeleteStorageFile = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(L10n.deleteBackup, role: .destructive) {
                guard let file = pendingDeleteStorageFile else { return }
                pendingDeleteStorageFile = nil
                Task { await storage.delete(file) }
            }
            Button(L10n.cancel, role: .cancel) { pendingDeleteStorageFile = nil }
        } message: {
            Text(storage.destination?.databricksConnectionID == nil ? L10n.backupStorageDeleteGoogleDescription : L10n.backupStorageDeleteDescription)
        }
        .dahliaModal {
            if let generation = model.restoreGeneration {
                restoreDialog(generation)
            }
        }
    }

    /// Create and import, above the list of backups in the selected destination.
    @ViewBuilder
    private var backupActions: some View {
        HStack {
            Button(L10n.createBackupEllipsis) {
                model.errorMessage = nil
                navigation.presentSettingsModal(.backup(
                    model: model,
                    storage: storage,
                    recording: captionViewModel,
                    showUnprocessed: onShowUnprocessedRecordings
                ))
            }
            .buttonStyle(.dahlia(.primary))
            .disabled(!isAvailable || model.isBusy || storage.isBusy)
            Button(L10n.importBackup) { importBackup() }
                .buttonStyle(.dahlia())
                .disabled(model.isBusy)
            if model.isBusy {
                ProgressView().controlSize(.small)
            }
        }
        if let statusMessage = model.statusMessage {
            SettingsStatusMessage(text: statusMessage, systemImage: "checkmark.circle", tint: .green)
        }
        if let errorMessage = model.errorMessage {
            SettingsStatusMessage(text: errorMessage, systemImage: "exclamationmark.triangle", tint: .orange)
        }
    }

    private var localBackupsSection: some View {
        Section {
            backupActions
            if model.generations.isEmpty {
                ContentUnavailableView(
                    L10n.noBackups,
                    systemImage: "externaldrive.badge.timemachine",
                    description: Text(L10n.noBackupsDescription)
                )
            } else {
                ForEach(model.generations) { generation in
                    generationRow(generation)
                }
            }
        } header: {
            Text(L10n.backupLocalCopies)
                .font(.dahliaSectionHeader)
        }
    }

    private func closeGoogleConsent() {
        googleConsent.pendingDisclosure = nil
        guard googleConsent.consumeConsent() else { return }
        Task { await storage.authorize(accounts: googleAccounts) }
    }

    private var storageSection: some View {
        Section {
            BackupDestinationPicker(repository: storage.repository, oauth: storage.oauth, options: storage.options, selection: storage.destination) {
                storage.select($0)
            }
            HStack {
                if storage.options.isEmpty {
                    Button(L10n.manageProviders) { navigation.openSettings(category: .providers) }.buttonStyle(.dahlia())
                }
                Button(L10n.storageSettings) { navigation.openSettings(category: .storage) }.buttonStyle(.dahlia())
            }
        } header: {
            Text(L10n.backupStorageTitle).font(.dahliaSectionHeader)
        } footer: {
            switch storage.destination {
            case .google: Text(L10n.backupStorageGoogleDescription)
            case .databricks: Text(L10n.backupStorageDatabricksDescription)
            case nil: Text(L10n.backupStorageThisMacOnlyDescription)
            }
        }
    }

    /// Backups in the destination. Creating and restoring move them through this Mac without showing a local copy.
    private var remoteBackupsSection: some View {
        Section {
            backupActions
            HStack {
                Button(L10n.backupDriveRefresh) { Task { await storage.refresh() } }
                    .buttonStyle(.dahlia())
                    .disabled(storage.isBusy)
                if storage.needsAuthorization {
                    Button(L10n.googleCalendarConnect) { googleConsent.request(.drive) }
                        .buttonStyle(.dahlia())
                        .disabled(storage.isBusy)
                }
                if storage.isBusy {
                    ProgressView().controlSize(.small)
                    Button(L10n.cancel) { storage.cancel() }.buttonStyle(.dahlia())
                }
            }
            if let status = storage.statusMessage {
                SettingsStatusMessage(text: status, systemImage: "checkmark.circle", tint: .green)
            }
            if let error = storage.errorMessage {
                SettingsStatusMessage(text: error, systemImage: "exclamationmark.triangle", tint: .orange)
            }
            if storage.files.isEmpty, !storage.isBusy, storage.errorMessage == nil {
                Text(L10n.noBackups).foregroundStyle(.secondary)
            }
            ForEach(storage.files) { file in
                LabeledContent {
                    HStack {
                        Button(L10n.restoreBackup) { Task { await restore(file) } }
                            .buttonStyle(.dahlia())
                            .disabled(!captionViewModel.canSwitchWorkspace || model.hasWorkInProgress)
                        Button(L10n.delete, role: .destructive) { pendingDeleteStorageFile = file }
                            .buttonStyle(.dahlia(.destructive))
                    }
                    .disabled(storage.isBusy || model.isBusy)
                } label: {
                    Text(file.name)
                    Text([
                        file.modifiedAt?.formatted(date: .abbreviated, time: .standard),
                        file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                    ].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(L10n.backups).font(.dahliaSectionHeader)
        }
    }

    private func restore(_ file: ProviderStorageFile) async {
        let revision = model.restoreRevision
        guard let service = model.backupService, let generation = await storage.download(file, into: service) else { return }
        await model.beginRestore(generation, transferCopy: true, revision: revision)
    }

    private func restoreDialog(_ generation: BackupGeneration) -> some View {
        ZStack {
            DahliaModalBackdrop { if !model.isBusy { model.dismissRestore() } }
            VStack(alignment: .leading, spacing: 16) {
                Text(L10n.restoreBackupConfirmation).font(.dahliaHeadline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach($model.restoreSelections) { $selection in
                            restoreRow($selection)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 320)
                Text(L10n.workspaceBackupRestoreDescription).font(.dahliaBody).foregroundStyle(.secondary)
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button(L10n.cancel) { model.dismissRestore() }
                        .buttonStyle(.dahlia())
                        .keyboardShortcut(.cancelAction)
                    Button(L10n.restoreBackup) {
                        Task {
                            guard captionViewModel.canSwitchWorkspace else { return }
                            if await model.prepareRestore(generation) {
                                // The restore works from its own staged copy.
                                await model.dismissRestore().value
                                BackupRelaunchCoordinator.relaunchAfterTermination(restoreState: settings.restoreState)
                            }
                        }
                    }
                    .buttonStyle(.dahlia(.primary))
                    .disabled(!captionViewModel.canSwitchWorkspace || !model.canRestore)
                }
                if model.isBusy { ProgressView().controlSize(.small) }
            }
            .disabled(model.isBusy)
            .padding(24)
            .frame(maxWidth: 520)
            .dahliaModalSurface()
        }
    }

    private func restoreRow(_ selection: Binding<BackupRestoreSelection>) -> some View {
        let workspace = selection.wrappedValue.workspace
        let canOverwrite = model.canOverwrite(workspaceId: workspace.id)
        return VStack(alignment: .leading, spacing: 8) {
            Text(workspace.name).font(.dahliaHeadline)
            Text(TypeID.encode(workspace.id, as: .workspace)).font(.dahliaSecondary).foregroundStyle(.secondary)
            Picker(L10n.backupRestoreMode, selection: selection.mode) {
                Text(L10n.backupSkipWorkspace).font(.dahliaBody).tag(nil as WorkspaceBackupRestoreRequest.Mode?)
                Text(L10n.backupOverwriteOriginalWorkspace).font(.dahliaBody)
                    .tag(WorkspaceBackupRestoreRequest.Mode.overwrite as WorkspaceBackupRestoreRequest.Mode?)
                    .disabled(!canOverwrite)
                Text(L10n.backupRestoreAsNewWorkspace).font(.dahliaBody)
                    .tag(WorkspaceBackupRestoreRequest.Mode.newWorkspace as WorkspaceBackupRestoreRequest.Mode?)
            }
            if selection.wrappedValue.mode == .newWorkspace {
                TextField(L10n.workspaceName, text: selection.name)
            }
            if !canOverwrite {
                Text(L10n.backupRestoreTargetUnavailable).font(.dahliaSecondary).foregroundStyle(.secondary)
            }
        }
    }

    package nonisolated static func unprocessedRecordingsTargetWorkspaceID(
        in items: [BackupPreflightItem],
        currentWorkspaceID: UUID?,
        canSwitchWorkspace: Bool
    ) -> UUID? {
        if let currentWorkspaceID,
           items.contains(where: { $0.workspaceId == currentWorkspaceID }) {
            return currentWorkspaceID
        }
        return canSwitchWorkspace ? items.first?.workspaceId : nil
    }

    private func generationRow(_ generation: BackupGeneration) -> some View {
        LabeledContent {
            HStack {
                Button(L10n.exportBackup) { exportBackup(generation) }
                    .buttonStyle(.dahlia())
                    .disabled(!generation.isValid || model.isBusy)
                Button(L10n.restoreBackup) {
                    let revision = model.restoreRevision
                    Task { await model.beginRestore(generation, transferCopy: false, revision: revision) }
                }
                .buttonStyle(.dahlia())
                .disabled(
                    !generation.isValid
                        || model.isBusy
                        || !captionViewModel.canSwitchWorkspace
                        || model.hasWorkInProgress
                )
                Button(L10n.delete, role: .destructive) { pendingDeleteGeneration = generation }
                    .buttonStyle(.dahlia(.destructive))
                    .disabled(model.isBusy)
            }
        } label: {
            if let metadata = generation.metadata {
                Text(L10n.backupWorkspaceCount(metadata.workspaces.count))
                Text(metadata.workspaces.map(\.name).joined(separator: ", ")).lineLimit(2)
                Text(metadata.createdAt.formatted(date: .abbreviated, time: .standard))
                Text(L10n.backupGenerationDetail(
                    schemaVersion: metadata.schemaVersion,
                    appVersion: metadata.appVersion,
                    size: ByteCountFormatter.string(fromByteCount: generation.fileSize, countStyle: .file)
                ))
                if metadata.reason == .beforeRestore {
                    Text(L10n.beforeRestoreBackup)
                }
            } else {
                Text(generation.fileURL.lastPathComponent)
                Text(generation.validationError ?? L10n.invalidBackup)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func importBackup() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [BackupFileFormat.contentType]
        let isTransferCopy = storage.destination != nil
        let revision = model.restoreRevision
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let isAccessing = url.startAccessingSecurityScopedResource()
                defer {
                    if isAccessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                // With a destination, a file from disk is only something to restore from, so go straight to restoring.
                guard let generation = await model.importBackup(from: url, transferCopy: isTransferCopy), isTransferCopy else { return }
                model.statusMessage = nil
                await model.beginRestore(generation, transferCopy: true, revision: revision)
            }
        }
    }

    private func exportBackup(_ generation: BackupGeneration) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: generation.fileURL.pathExtension) ?? .data]
        panel.nameFieldStringValue = generation.fileURL.lastPathComponent
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                let isAccessing = url.startAccessingSecurityScopedResource()
                defer {
                    if isAccessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                await model.exportBackup(generation, to: url)
            }
        }
    }
}
