import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// Settings → Profile: edits Dahlia's own profile file, or names a file another tool keeps (such as `~/.vibe/profile`).
package struct UserProfileSettingsView: View {
    @Preference private var filePath: String
    @State private var model: UserProfileSettingsModel
    private let locator: PiAgentDirectoryLocator

    package init(defaults: UserDefaults? = nil, locator: PiAgentDirectoryLocator = .init()) {
        _filePath = Preference(wrappedValue: "", PreferenceKey(UserProfile.filePathKey()), store: defaults)
        self.locator = locator
        _model = State(initialValue: UserProfileSettingsModel(locator: locator))
    }

    package var body: some View {
        Form {
            Section {
                Picker(L10n.userProfileSource, selection: usesFile) {
                    Text(L10n.userProfileSourceDahlia).font(.dahliaBody).tag(false)
                    Text(L10n.userProfileSourceFile).font(.dahliaBody).tag(true)
                }
                .disabled(model.isSaving)
                if !filePath.isEmpty {
                    LabeledContent(L10n.userProfileFile) {
                        HStack {
                            Text(filePath).textSelection(.enabled).lineLimit(1).truncationMode(.middle).help(filePath)
                            Button(L10n.userProfileChooseFile, action: chooseFile)
                                .disabled(model.isSaving)
                        }
                    }
                }
            } footer: {
                Text(filePath.isEmpty ? L10n.userProfileHelp : L10n.userProfileFileHelp)
            }
            Section {
                if model.isLoading || model.loadedURL != profileURL {
                    ProgressView()
                } else if filePath.isEmpty {
                    TextEditor(text: $model.text)
                        .disabled(model.isLoading || model.isSaving)
                        .multilineTextAlignment(.leading)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 240)
                        .accessibilityLabel(L10n.userProfile)
                    HStack {
                        Spacer()
                        Button(L10n.save) { Task { await model.save() } }
                            .buttonStyle(.dahlia(.primary))
                            .disabled(model.isLoading || model.isSaving || model.text == model.savedText)
                    }
                } else if model.text.nilIfBlank == nil {
                    Text(L10n.userProfileFileEmpty).foregroundStyle(.secondary)
                } else {
                    // Read only: the file belongs to the tool that writes it.
                    Text(model.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let error = model.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task(id: filePath) {
            await model.load(profileURL)
        }
    }

    private var profileURL: URL {
        filePath.isEmpty ? UserProfile.managedURL(locator: locator) : URL(filePath: filePath)
    }

    private var usesFile: Binding<Bool> {
        Binding(get: { !filePath.isEmpty }, set: { usesFile in
            if usesFile { chooseFile() } else { filePath = "" }
        })
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        // Profiles other tools write are often in a hidden folder.
        panel.showsHiddenFiles = true
        panel.begin { response in
            Task {
                guard let url = await model.selectFile(response == .OK ? panel.url : nil) else { return }
                filePath = url.path
            }
        }
    }
}
