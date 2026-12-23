import Foundation

/// Reads the TCC AudioCapture status without prompting. macOS has no public API for it, so this uses
/// TCC's `TCCAccessPreflight` SPI and falls back to `.requiresReview` when the symbol is unavailable.
enum SystemAudioPermissionPreflight {
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int

    static func readStatus() -> AppPermissionStatus {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW) else {
            return .requiresReview
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "TCCAccessPreflight") else {
            return .requiresReview
        }
        return status(fromPreflightResult: unsafeBitCast(symbol, to: Preflight.self)("kTCCServiceAudioCapture" as CFString, nil))
    }

    static func status(fromPreflightResult result: Int) -> AppPermissionStatus {
        switch result {
        case 0: .granted
        case 1: .denied
        default: .notDetermined
        }
    }
}
