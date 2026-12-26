import AppKit
import CoreAudio

struct CallActivity: Encodable {
    let active: Set<String>
    let eligible: Set<String>

    static func isMeetingWindowTitle(_ title: String) -> Bool {
        title.contains(/Meet - |[a-z]{3}-[a-z]{4}-[a-z]{3}|Zoom Meeting|Zoom Webinar|\(Meeting\) \| Microsoft Teams/)
    }

    private static func browsersShowingMeetings() -> Set<String> {
        guard CGPreflightScreenCaptureAccess(),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return Set(windows.compactMap { window in
            guard let title = window[kCGWindowName as String] as? String, isMeetingWindowTitle(title),
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let owner = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return nil }
            return AudioApps.browserName(windowOwner: owner)
        })
    }

    static func sample(checkWindows: Bool) throws -> Self {
        var active = Set<String>()
        for process in try AudioHardwareSystem.shared.processes {
            do {
                if try process.isRunningInput, let identifier = try process.bundleID,
                   let name = AudioApps.audioProcessName(identifier) { active.insert(name) }
            } catch let error as NSError where error.code == Int(kAudioHardwareBadObjectError) { continue }
        }
        let native = active.subtracting(AudioApps.browsers)
        let visible = checkWindows && native != active ? browsersShowingMeetings() : []
        return Self(active: active, eligible: native.union(active.intersection(visible)))
    }
}

func observeAudio<Value: Encodable>(_ sample: () throws -> Value) throws {
    let encoder = JSONEncoder()
    while readLine() != nil {
        let snapshot = autoreleasepool { try? sample() }
        var output = try encoder.encode(snapshot)
        output.append(10)
        try FileHandle.standardOutput.write(contentsOf: output)
    }
}
