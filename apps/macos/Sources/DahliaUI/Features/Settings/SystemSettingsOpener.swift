import AppKit

@MainActor
package protocol SystemSettingsOpening {
    func openSettings(for permission: AppPermission) -> Bool
}

@MainActor
package struct SystemSettingsOpener: SystemSettingsOpening {
    package func openSettings(for permission: AppPermission) -> Bool {
        openFirstAvailable(Self.urls(for: permission))
    }

    package func openSoundInputSettings() -> Bool {
        openFirstAvailable(Self.soundInputURLs)
    }

    private func openFirstAvailable(_ urls: [URL]) -> Bool {
        let workspace = NSWorkspace.shared
        for url in urls where workspace.open(url) {
            return true
        }
        return false
    }

    package static let soundInputURLs = [
        URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input"),
        URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension"),
    ].compactMap(\.self)

    package static func urls(for permission: AppPermission) -> [URL] {
        let anchor = switch permission {
        case .systemAudio: "Privacy_AudioCapture"
        case .screenRecording: "Privacy_ScreenCapture"
        case .microphone: "Privacy_Microphone"
        case .calendar: "Privacy_Calendars"
        }
        var urls: [URL?] = []
        if permission == .systemAudio {
            urls.append(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)"))
        }
        urls.append(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)"))
        urls.append(URL(string: "x-apple.systempreferences:com.apple.preference.security"))
        return urls.compactMap(\.self)
    }
}
