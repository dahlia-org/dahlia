import Foundation

/// Stable file locations shared by storage, export rendering, and sandbox configuration.
package enum ScreenshotStorageLocation {
    package static var directory: URL {
        DahliaApplicationSupport.currentDirectoryURL.appending(path: "FileStore", directoryHint: .isDirectory)
    }

    package static func originalFileURL(reference: String) -> URL? {
        guard let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)) else { return nil }
        return directory.appending(path: source.cacheKey(variant: .original))
    }

    package static func croppedFileURL(reference: String) -> URL? {
        guard let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)) else { return nil }
        return directory.appending(path: source.cacheKey(variant: .cropped))
    }

    package static func displayFileURL(reference: String, cropRect: ScreenshotCropRect?) -> URL? {
        cropRect?.validated != nil ? croppedFileURL(reference: reference) : originalFileURL(reference: reference)
    }
}
