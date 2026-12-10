import AppKit
import CoreGraphics

package struct ScreenshotWindowOption: Identifiable, Equatable {
    package struct Snapshot: Equatable, Sendable {
        package let windowID: CGWindowID
        package let appName: String?
        package let bundleIdentifier: String?
        package let title: String?
        package let frame: CGRect
        package let windowLayer: Int
        package let isOnScreen: Bool

        package init(
            windowID: CGWindowID,
            appName: String? = nil,
            bundleIdentifier: String? = nil,
            title: String? = nil,
            frame: CGRect,
            windowLayer: Int,
            isOnScreen: Bool
        ) {
            self.windowID = windowID
            self.appName = appName
            self.bundleIdentifier = bundleIdentifier
            self.title = title
            self.frame = frame
            self.windowLayer = windowLayer
            self.isOnScreen = isOnScreen
        }
    }

    package let id: CGWindowID
    package let appName: String
    package let title: String
    package let isOnScreen: Bool

    package var displayName: String {
        title.isEmpty ? appName : "\(appName) — \(title)"
    }

    package static func build(from snapshots: [Snapshot], excludingBundleID bundleID: String?) -> [Self] {
        snapshots
            .compactMap { snapshot in
                guard snapshot.frame.width > 0,
                      snapshot.frame.height > 0,
                      snapshot.windowLayer == 0 else {
                    return nil
                }

                let title = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !title.isEmpty else { return nil }
                guard snapshot.bundleIdentifier != bundleID else { return nil }

                let trimmedAppName = snapshot.appName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let appName = trimmedAppName.isEmpty ? "不明" : trimmedAppName

                return Self(
                    id: snapshot.windowID,
                    appName: appName,
                    title: title,
                    isOnScreen: snapshot.isOnScreen
                )
            }
            .sorted(by: sort)
    }

    /// 会議リンクを開いたアプリのウィンドウのうち、開く前になかったもの、なければ開く前からタイトルが変わったもの。
    /// 前者は PWA や新しいウィンドウ、後者は既存のウィンドウにタブで開いた場合にあたる。
    /// `snapshots` は前面から順に並べ、`titlesBeforeOpening` にはリンクを開く直前の `Snapshot.titlesOnScreen()` を渡す。
    package static func meetingWindowID(
        from snapshots: [Snapshot],
        bundleIdentifier: String,
        titlesBeforeOpening: [CGWindowID: String]
    ) -> CGWindowID? {
        let candidates = meetingWindowCandidates(from: snapshots, bundleIdentifier: bundleIdentifier)
        let opened = candidates.first { titlesBeforeOpening[$0.windowID] == nil }
            ?? candidates.first { titlesBeforeOpening[$0.windowID] != $0.title }
        return opened?.windowID
    }

    /// 指定アプリの、画面上で最も前面にあるウィンドウ。`snapshots` は前面から順に並べる。
    package static func frontmostWindowID(from snapshots: [Snapshot], bundleIdentifier: String) -> CGWindowID? {
        meetingWindowCandidates(from: snapshots, bundleIdentifier: bundleIdentifier).first?.windowID
    }

    /// 取得対象の一覧に出る（タイトルのある通常の）ウィンドウに限る。
    /// 翻訳の吹き出しや Picture in Picture など、同じアプリの小さな補助ウィンドウは会議画面ではない。
    private static func meetingWindowCandidates(from snapshots: [Snapshot], bundleIdentifier: String) -> [Snapshot] {
        snapshots.filter {
            $0.bundleIdentifier?.lowercased() == bundleIdentifier.lowercased()
                && $0.windowLayer == 0
                && $0.title?.isEmpty == false
                && $0.frame.width >= 400 && $0.frame.height >= 300
        }
    }

    private static func sort(lhs: Self, rhs: Self) -> Bool {
        let appOrder = lhs.appName.localizedCaseInsensitiveCompare(rhs.appName)
        if appOrder != .orderedSame {
            return appOrder == .orderedAscending
        }

        let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        if titleOrder != .orderedSame {
            return titleOrder == .orderedAscending
        }

        return lhs.id < rhs.id
    }

    package init(id: CGWindowID, appName: String, title: String, isOnScreen: Bool) {
        self.id = id
        self.appName = appName
        self.title = title
        self.isOnScreen = isOnScreen
    }
}

package extension ScreenshotWindowOption.Snapshot {
    /// 画面上の通常ウィンドウの ID とタイトル。`onScreen()` と同じ情報源なので、後で差分を取れる。
    static func titlesOnScreen() -> [CGWindowID: String] {
        Dictionary(
            windowInfo(options: [.optionOnScreenOnly, .excludeDesktopElements]).compactMap { window in
                guard window[kCGWindowLayer] as? Int == 0,
                      let windowID = window[kCGWindowNumber] as? CGWindowID else { return nil }
                return (windowID, title(of: window))
            },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// 画面上のウィンドウ。前面から順に並ぶ。
    static func onScreen() -> [Self] {
        snapshots(from: windowInfo(options: [.optionOnScreenOnly, .excludeDesktopElements]), defaultOnScreen: true)
    }

    /// 別 Space や最小化を含む全ウィンドウ。ScreenCaptureKit を呼ばずに CGWindowList から取得する。
    static func allWindows() -> [Self] {
        snapshots(from: windowInfo(options: [.optionAll, .excludeDesktopElements]), defaultOnScreen: false)
    }

    /// ウィンドウがまだあるか。別のデスクトップにあるものや最小化したものも「ある」とみなす。
    static func exists(_ windowID: CGWindowID) -> Bool {
        windowInfo(options: [.optionAll])
            .contains { $0[kCGWindowNumber] as? CGWindowID == windowID }
    }

    private static func snapshots(
        from windows: [[CFString: Any]],
        defaultOnScreen: Bool
    ) -> [Self] {
        var bundleIdentifiers: [pid_t: String?] = [:]
        return windows.compactMap { window in
            guard let windowID = window[kCGWindowNumber] as? CGWindowID,
                  let processID = window[kCGWindowOwnerPID] as? pid_t else { return nil }
            let bundleIdentifier = bundleIdentifiers[processID]
                ?? NSRunningApplication(processIdentifier: processID)?.bundleIdentifier
            bundleIdentifiers[processID] = bundleIdentifier
            let isOnScreen = (window[kCGWindowIsOnscreen] as? Bool) ?? defaultOnScreen
            return Self(
                windowID: windowID,
                appName: window[kCGWindowOwnerName] as? String,
                bundleIdentifier: bundleIdentifier,
                title: title(of: window),
                frame: (window[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } ?? .zero,
                windowLayer: window[kCGWindowLayer] as? Int ?? 0,
                isOnScreen: isOnScreen
            )
        }
    }

    private static func windowInfo(options: CGWindowListOption) -> [[CFString: Any]] {
        CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] ?? []
    }

    private static func title(of window: [CFString: Any]) -> String {
        (window[kCGWindowName] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
