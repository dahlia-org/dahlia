import AppKit
import CoreAudio

struct CallActivity: Encodable {
    let active: Set<String>
    let eligible: Set<String>

    static let apps = [
        "Zoom": ["us.zoom.xos", "us.zoom.caphost"], "Teams": ["com.microsoft.teams2", "com.microsoft.teams"],
        "Slack": ["com.tinyspeck.slackmacgap"], "Discord": ["com.hnc.discord"],
        "Webex": ["cisco-systems.spark", "com.cisco.webexmeetingsapp"], "FaceTime": ["com.apple.facetime"],
    ]
    static let browsers = [
        "Chrome": "com.google.chrome", "Edge": "com.microsoft.edgemac", "Brave": "com.brave.browser",
        "Arc": "company.thebrowser.browser", "Firefox": "org.mozilla.firefox", "Chromium": "org.chromium.chromium",
        "Vivaldi": "com.vivaldi.vivaldi", "Opera": "com.operasoftware.opera", "Atlas": "com.openai.atlas.web",
        "Comet": "ai.perplexity.comet",
    ]

    static func context(_ identifier: String) -> String? {
        let normalized = identifier.lowercased()
        func matches(_ prefix: String) -> Bool { normalized == prefix || normalized.hasPrefix(prefix + ".") }
        if let app = apps.first(where: { $0.value.contains(where: matches) }) { return app.key }
        if matches("com.google.chrome.app") { return "Chrome" }
        return browsers.first { matches($0.key == "Firefox" ? $0.value : $0.value + ".helper") }?.key
    }

    static func meetingWindow(_ title: String) -> Bool {
        title.contains(/Meet - |[a-z]{3}-[a-z]{4}-[a-z]{3}|Zoom Meeting|Zoom Webinar|\(Meeting\) \| Microsoft Teams/)
    }

    static func visibleBrowsers() -> Set<String> {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return Set(windows.compactMap { window in
            guard let title = window[kCGWindowName as String] as? String, meetingWindow(title),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased() else { return nil }
            return browsers.first { $0.value == owner }?.key
        })
    }

    static func sample(checkWindows: Bool) throws -> Self {
        var active = Set<String>()
        for process in try AudioHardwareSystem.shared.processes {
            do {
                if try process.isRunningInput, let identifier = try process.bundleID,
                   let name = context(identifier) { active.insert(name) }
            } catch let error as NSError where error.code == Int(kAudioHardwareBadObjectError) { continue }
        }
        let native = active.subtracting(browsers.keys)
        let visible = checkWindows && native != active ? visibleBrowsers() : []
        return Self(active: active, eligible: native.union(active.intersection(visible)))
    }
}

func observeAudio<Value: Encodable>(_ sample: () throws -> Value) throws {
    while readLine() != nil {
        let snapshot = autoreleasepool { try? sample() }
        var output = try JSONEncoder().encode(snapshot)
        output.append(10)
        try FileHandle.standardOutput.write(contentsOf: output)
    }
}
