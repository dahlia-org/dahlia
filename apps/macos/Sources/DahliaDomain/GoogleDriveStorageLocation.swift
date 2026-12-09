import Foundation

/// The app-created folder directly under My Drive, saved per Google provider account on this Mac.
package struct GoogleDriveStorageLocation: Equatable, Sendable {
    package static let defaultFolderName = "Dahlia"
    package let folderName: String

    package init?(_ value: String) {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains(where: { $0.isNewline || "/\\".contains($0) }) else { return nil }
        folderName = name
    }

}
