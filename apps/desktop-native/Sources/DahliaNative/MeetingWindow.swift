import AppKit

struct MeetingWindow {
    struct Target: Hashable, Encodable {
        let id: CGWindowID
        let pid: pid_t
    }

    let target: Target
    let application: String
    let title: String
    let size: CGSize
    let visible: Bool

    static func snapshot() -> [Self]? {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
              as? [[String: Any]] else { return nil }
        var owners: [pid_t: String] = [:]
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, id > 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid > 0, pid != getppid(),
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  let owner = owners[pid] ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return nil }
            owners[pid] = owner
            return Self(target: Target(id: id, pid: pid), application: owner,
                        title: window[kCGWindowName as String] as? String ?? "", size: frame.size,
                        visible: window[kCGWindowIsOnscreen as String] as? Bool == true)
        }
    }
}

struct MeetingWindowSelection {
    private let application: String
    private let previous: [MeetingWindow.Target: String]
    private(set) var selected: MeetingWindow.Target?

    init(application: String, before: [MeetingWindow]) {
        self.application = application
        previous = before.reduce(into: [:]) { titles, window in
            if window.application == application { titles[window.target] = window.title }
        }
    }

    mutating func update(_ windows: [MeetingWindow]) {
        let owned = windows.filter { $0.application == application }
        if let selected, owned.contains(where: { $0.target == selected }) { return }
        let candidates = owned.filter {
            $0.visible && $0.size.width >= 400 && $0.size.height >= 300 && !$0.title.trimmingCharacters(in: .whitespaces).isEmpty
        }
        let newWindows = candidates.filter { previous[$0.target] == nil }
        let matches = newWindows.isEmpty ? candidates.filter { previous[$0.target] != $0.title } : newWindows
        selected = matches.count == 1 ? matches.first?.target : nil
    }
}

private func reportMeetingWindow(_ target: MeetingWindow.Target?) throws {
    var line = try JSONEncoder().encode(target)
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

func followMeetingLink(_ request: OpenMeetingLink) async throws {
    let before = MeetingWindow.snapshot()
    guard let opened = await request.openForCapture() else { throw NativeError("リンクを開けませんでした。") }
    try reportMeetingWindow(nil)
    guard let before, let application = opened.bundleIdentifier, !application.isEmpty else { return }
    var selection = MeetingWindowSelection(application: application, before: before)
    for seconds in [1, 2, 4, 8, 16] {
        try await Task.sleep(for: .seconds(seconds))
        guard let windows = MeetingWindow.snapshot() else {
            try reportMeetingWindow(nil)
            return
        }
        let last = selection.selected
        selection.update(windows)
        if last != selection.selected { try reportMeetingWindow(selection.selected) }
    }
}
