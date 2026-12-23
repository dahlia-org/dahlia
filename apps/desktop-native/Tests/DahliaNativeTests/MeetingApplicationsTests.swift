import Foundation
import Testing
@testable import DahliaNative

@Test func meetingBrowserRequiresBothWebSchemesAndHTML() {
    var info: [String: Any] = ["CFBundleURLTypes": [["CFBundleURLSchemes": ["http", "HTTPS"]]]]
    #expect(!MeetingApplication.isBrowser(info))
    info["CFBundleDocumentTypes"] = [["LSItemContentTypes": ["public.html"]]]
    #expect(MeetingApplication.isBrowser(info))
    info["CFBundleURLTypes"] = [["CFBundleURLSchemes": ["https"]]]
    #expect(!MeetingApplication.isBrowser(info))
}

@Test func meetingApplicationsStayScopedAndDoNotPublishLocations() async throws {
    let location = URL(filePath: "/private/example.app")
    let zoom = MeetingApplication(id: "us.zoom.xos", name: "Zoom", service: .zoom, location: location, webApp: nil)
    let browser = MeetingApplication(id: "test.browser", name: "Browser", service: nil, location: location, webApp: nil)
    let json = try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(zoom))
    #expect(json == ["id": zoom.id, "name": zoom.name, "service": "zoom"])
    for (address, expected) in [
        ("https://org.zoom.us/j/123", [zoom.id, browser.id]), ("https://notzoom.us/j/123", [browser.id]),
        ("https://zoom.us.example.org/", [browser.id]), ("https://user@zoom.us/", []), ("http://zoom.us/", []),
    ] {
        let request = try OpenMeetingLink(url: #require(URL(string: address)), applications: [zoom.id, browser.id])
        var tried: [String] = []
        let opened = await request.open(installed: { [zoom, browser] }) { app, url in
            #expect(url == request.url)
            tried.append(app.id)
            return app.id == browser.id
        }
        #expect(tried == expected)
        #expect(opened == !expected.isEmpty)
    }
    let missing = try OpenMeetingLink(url: #require(URL(string: "https://zoom.us/")), applications: ["unlisted.app"])
    let opened = await missing.open(installed: { [zoom, browser] }) { _, _ in true }
    #expect(!opened)
}

@Test func onlyInstalledMeetWebAppsUseTheirChromeProfile() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let shortcut = String(repeating: "a", count: 32)
    var info = ["CrAppModeShortcutID": shortcut, "CrBundleIdentifier": "com.google.Chrome",
                "CrAppModeShortcutURL": "https://meet.google.com/", "CrAppModeUserDataDir": "\(directory.path)/-/Web Applications"]
    #expect(MeetWebApp(id: "fixture", info: info) == nil)
    let manifest = directory.appending(path: "Profile 2/Web Applications/Manifest Resources/\(shortcut)")
    try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let app = try #require(MeetWebApp(id: "fixture", info: info))
    let url = try #require(URL(string: "https://meet.google.com/abc"))
    #expect(app.arguments(for: url) == ["--user-data-dir=\(directory.path)", "--profile-directory=Profile 2",
                                       "--app-id=\(shortcut)", "--app-launch-url-for-shortcuts-menu-item=\(url.absoluteString)"])
    info["CrAppModeShortcutURL"] = "https://teams.microsoft.com/"
    #expect(MeetWebApp(id: "fixture", info: info) == nil)
}
