import AppKit
import Foundation

enum MeetingService: String, Encodable, CaseIterable {
    case googleMeet, zoom, teams, slack

    var domain: String {
        switch self {
        case .googleMeet: "meet.google.com"
        case .zoom: "zoom.us"
        case .teams: "teams.microsoft.com"
        case .slack: "slack.com"
        }
    }

    var applications: [String] {
        switch self {
        case .googleMeet: ["com.google.Chrome"]
        case .zoom: ["us.zoom.xos"]
        case .teams: ["com.microsoft.teams2", "com.microsoft.teams"]
        case .slack: ["com.tinyspeck.slackmacgap"]
        }
    }

    func matches(_ host: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }
}

struct MeetingApplication: Encodable {
    let id: String
    let name: String
    let service: MeetingService?
    let location: URL
    let webApp: MeetWebApp?

    private enum CodingKeys: CodingKey { case id, name, service }

    static func isBrowser(_ info: [String: Any]) -> Bool {
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = Set(types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() })
        guard schemes.isSuperset(of: ["http", "https"]),
              let documents = info["CFBundleDocumentTypes"] as? [[String: Any]] else { return false }
        return documents.contains { document in
            let identifiers = document["LSItemContentTypes"] as? [String] ?? []
            let extensions = document["CFBundleTypeExtensions"] as? [String] ?? []
            return identifiers.contains { ["public.html", "public.xhtml"].contains($0.lowercased()) }
                || extensions.contains { ["html", "htm", "xhtml", "xht"].contains($0.lowercased()) }
        }
    }

    private static func application(at location: URL, service: MeetingService?) -> Self? {
        guard let bundle = Bundle(url: location), let id = bundle.bundleIdentifier,
              let info = bundle.infoDictionary, info["CrAppModeShortcutID"] == nil,
              service?.applications.contains(id) ?? isBrowser(info) else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? FileManager.default.displayName(atPath: location.path)
        return Self(id: id, name: name, service: service, location: location, webApp: nil)
    }

    static func installed() -> [Self] {
        let workspace = NSWorkspace.shared
        let handlers = workspace.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        var choices = handlers.compactMap { application(at: $0, service: nil) }
        for service in MeetingService.allCases {
            for identifier in service.applications {
                guard let url = workspace.urlForApplication(withBundleIdentifier: identifier),
                      let app = application(at: url, service: service) else { continue }
                choices.append(app)
            }
        }
        if let chrome = choices.first(where: { $0.id == "com.google.Chrome" }), let webApp = MeetWebApp.installed() {
            choices.append(Self(id: webApp.id, name: "Google Meet (PWA)", service: .googleMeet,
                                location: chrome.location, webApp: webApp))
        }
        var seen = Set<String>()
        return choices.filter { seen.insert($0.id.lowercased()).inserted }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

struct MeetingOpening: Sendable {
    let bundleIdentifier: String?

    static func launch(_ app: MeetingApplication?, url: URL) async -> Self? {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.promptsUserIfNeeded = true
        return await withCheckedContinuation { continuation in
            let completion: @Sendable (NSRunningApplication?, Error?) -> Void = { running, error in
                continuation.resume(returning: error == nil ? Self(bundleIdentifier: running?.bundleIdentifier) : nil)
            }
            guard let app else {
                NSWorkspace.shared.open(url, configuration: configuration, completionHandler: completion)
                return
            }
            if let webApp = app.webApp {
                configuration.arguments = webApp.arguments(for: url)
                configuration.createsNewApplicationInstance = true
                NSWorkspace.shared.openApplication(at: app.location, configuration: configuration, completionHandler: completion)
            } else {
                NSWorkspace.shared.open([url], withApplicationAt: app.location, configuration: configuration, completionHandler: completion)
            }
        }
    }
}

struct OpenMeetingLink: Decodable {
    let url: URL
    let applications: [String]

    private func candidates(_ installed: () -> [MeetingApplication]) -> [MeetingApplication]? {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              let host = url.host()?.lowercased(), !host.isEmpty, applications.count <= 2 else { return nil }
        guard !applications.isEmpty else { return [] }
        let choices = installed()
        return applications.compactMap { identifier in
            guard let app = choices.first(where: { $0.id == identifier }),
                  app.service?.matches(host) ?? true else { return nil }
            return app
        }
    }

    func open(
        installed: () -> [MeetingApplication] = MeetingApplication.installed,
        launch: (MeetingApplication, URL) async -> Bool = { await MeetingOpening.launch($0, url: $1) != nil }
    ) async -> Bool {
        for app in candidates(installed) ?? [] {
            if await launch(app, url) { return true }
        }
        return false
    }

    func openForCapture(
        installed: () -> [MeetingApplication] = MeetingApplication.installed,
        launch: (MeetingApplication?, URL) async -> MeetingOpening? = MeetingOpening.launch
    ) async -> MeetingOpening? {
        guard let choices = candidates(installed) else { return nil }
        for app in choices {
            if let opened = await launch(app, url) { return opened }
        }
        return await launch(nil, url)
    }
}
