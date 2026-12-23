import Foundation

struct MeetWebApp {
    let id: String
    let shortcut: String
    let dataDirectory: String
    let profile: String

    static func installed() -> Self? {
        let directory = URL.homeDirectory.appending(path: "Applications/Chrome Apps.localized")
        let locations = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )
        return locations?.filter { $0.pathExtension == "app" }.compactMap { location -> Self? in
            guard let bundle = Bundle(url: location), let id = bundle.bundleIdentifier,
                  let info = bundle.infoDictionary else { return nil }
            return Self(id: id, info: info)
        }.sorted { ($0.id, $0.dataDirectory) < ($1.id, $1.dataDirectory) }.first
    }

    init?(id: String, info: [String: Any]) {
        guard let shortcut = info["CrAppModeShortcutID"] as? String,
              shortcut.wholeMatch(of: /[a-p]{32}/) != nil,
              info["CrBundleIdentifier"] as? String == "com.google.Chrome",
              let target = info["CrAppModeShortcutURL"] as? String, let url = URL(string: target),
              url.scheme == "https", let host = url.host(), MeetingService.googleMeet.matches(host.lowercased()),
              let shim = info["CrAppModeUserDataDir"] as? String, let separator = shim.range(of: "/-/"),
              shim.hasPrefix("/") else { return nil }
        let directory = String(shim[..<separator.lowerBound])
        guard !directory.isEmpty, let profiles = try? FileManager.default.contentsOfDirectory(atPath: directory),
              let profile = profiles.sorted().first(where: { candidate in
                  candidate != "-" && FileManager.default.fileExists(
                      atPath: "\(directory)/\(candidate)/Web Applications/Manifest Resources/\(shortcut)"
                  )
              }) else { return nil }
        self.id = id
        self.shortcut = shortcut
        dataDirectory = directory
        self.profile = profile
    }

    func arguments(for url: URL) -> [String] {
        ["--user-data-dir=\(dataDirectory)", "--profile-directory=\(profile)", "--app-id=\(shortcut)",
         "--app-launch-url-for-shortcuts-menu-item=\(url.absoluteString)"]
    }
}
