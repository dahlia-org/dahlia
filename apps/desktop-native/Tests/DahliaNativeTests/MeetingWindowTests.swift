import Foundation
import Testing
@testable import DahliaNative

private func window(_ id: UInt32, _ title: String, app: String = "browser", pid: pid_t = 75,
                    visible: Bool = true, width: Int = 720) -> MeetingWindow {
    MeetingWindow(target: .init(id: id, pid: pid), application: app, title: title,
                  size: CGSize(width: width, height: 400), visible: visible)
}

@Test func meetingWindowPrioritizesNewWindowsAndReplacesClosedOnesOnly() throws {
    let tab = window(1, "Event")
    let lobby = window(2, "Lobby")
    let meeting = window(3, "Call")
    var selection = MeetingWindowSelection(application: "browser", before: [window(1, "Start")])
    selection.update([tab, lobby])
    #expect(selection.selected == lobby.target)
    selection.update([meeting, tab, window(2, "Lobby", visible: false)])
    #expect(selection.selected == lobby.target)
    selection.update([])
    #expect(selection.selected == nil)
    selection.update([meeting, tab])
    #expect(selection.selected == meeting.target)
    let value = try JSONDecoder().decode([String: Int].self, from: JSONEncoder().encode(selection.selected))
    #expect(value == ["id": 3, "pid": 75])
    selection.update([tab])
    #expect(selection.selected == tab.target)
}

@Test func meetingWindowDoesNotGuessBetweenUnrelatedOrAmbiguousCandidates() {
    let original = window(1, "Inbox")
    var selection = MeetingWindowSelection(application: "browser", before: [original, window(2, "Document", visible: false)])
    selection.update([original, window(2, "Document"), window(3, "  "), window(4, "Title", app: "other"),
                      window(5, "Small", width: 399), window(6, "Other space", visible: false)])
    #expect(selection.selected == nil)
    selection.update([window(1, "Changed"), window(2, "Also changed")])
    #expect(selection.selected == nil)
    selection.update([window(3, "New"), window(4, "Another new")])
    #expect(selection.selected == nil)
    selection.update([window(1, "Inbox", pid: 91)])
    #expect(selection.selected?.pid == 91)
}

@Test func meetingWindowUsesActualOpenerIncludingSystemFallback() async throws {
    let browser = MeetingApplication(id: "test.browser", name: "Browser", service: nil,
                                     location: URL(filePath: "/private/Browser.app"), webApp: nil)
    let link = try OpenMeetingLink(url: #require(URL(string: "https://meet.google.com/fixture")), applications: [browser.id])
    var attempts: [String] = []
    let opened = await link.openForCapture(installed: { [browser] }) { application, _ in
        attempts.append(application?.id ?? "system")
        return application == nil ? MeetingOpening(bundleIdentifier: "actual.app") : nil
    }
    #expect(attempts == [browser.id, "system"])
    #expect(opened?.bundleIdentifier == "actual.app")
    let invalid = try OpenMeetingLink(url: #require(URL(string: "http://example.com")), applications: [])
    let rejected = await invalid.openForCapture(launch: { _, _ in
        Issue.record("An invalid link cannot launch the default app")
        return nil
    })
    #expect(rejected == nil)
}
