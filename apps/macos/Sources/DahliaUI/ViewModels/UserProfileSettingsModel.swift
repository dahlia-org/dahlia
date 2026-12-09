import DahliaAI
import DahliaFoundation
import Foundation
import Observation

/// Owns editor loading and saving, so a replaced read cannot overwrite a newer source or user edits.
@MainActor
@Observable
package final class UserProfileSettingsModel {
    package var text = ""
    package private(set) var savedText = ""
    package private(set) var loadedURL: URL?
    package private(set) var isLoading = true
    package private(set) var isSaving = false
    package private(set) var error: String?
    private var loadID = UUID.v7()
    private let managedURL: URL
    private let read: @Sendable (URL) async -> String
    private let write: @Sendable (String) async throws -> Void

    package init(
        locator: PiAgentDirectoryLocator = .init(),
        read: @escaping @Sendable (URL) async -> String = { await UserProfile.read($0) },
        write: (@Sendable (String) async throws -> Void)? = nil
    ) {
        managedURL = UserProfile.managedURL(locator: locator)
        self.read = read
        self.write = write ?? { try await UserProfile.save($0, locator: locator) }
    }

    package func load(_ url: URL) async {
        let id = UUID.v7()
        loadID = id
        loadedURL = nil
        text = ""
        savedText = ""
        isLoading = true
        let content = await read(url)
        guard loadID == id, !Task.isCancelled else { return }
        text = content
        savedText = content
        loadedURL = url
        isLoading = false
        error = nil
    }

    /// Cancel leaves the draft untouched; a failed managed save keeps its source selected.
    package func selectFile(_ url: URL?) async -> URL? {
        guard let url, await save() else { return nil }
        return url
    }

    @discardableResult
    package func save() async -> Bool {
        guard loadedURL == managedURL, !isLoading, text != savedText else { return true }
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        let content = text
        do {
            try await write(content)
            savedText = content
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
