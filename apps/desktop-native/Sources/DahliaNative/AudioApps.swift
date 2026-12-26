enum AudioApps {
    private static let meetingApps = [
        "Zoom": ["us.zoom.xos", "us.zoom.caphost"], "Teams": ["com.microsoft.teams2", "com.microsoft.teams"],
        "Slack": ["com.tinyspeck.slackmacgap"], "Discord": ["com.hnc.discord"],
        "Webex": ["cisco-systems.spark", "com.cisco.webexmeetingsapp"], "FaceTime": ["com.apple.facetime"],
    ]
    private static let browsersByWindowOwner = [
        "com.google.chrome": "Chrome", "com.microsoft.edgemac": "Edge", "com.brave.browser": "Brave",
        "company.thebrowser.browser": "Arc", "org.mozilla.firefox": "Firefox", "org.chromium.chromium": "Chromium",
        "com.vivaldi.vivaldi": "Vivaldi", "com.operasoftware.opera": "Opera", "com.openai.atlas.web": "Atlas",
        "ai.perplexity.comet": "Comet",
    ]
    static let browsers = Set(browsersByWindowOwner.values)

    // Firefox uses its own ID. Chrome PWAs run as com.google.chrome.app.*.
    private static let audioProcessPrefixes = (
        meetingApps.flatMap { name, ids in ids.map { (name, $0) } } + [("Chrome", "com.google.chrome.app")]
            + browsersByWindowOwner.map { id, name in (name, name == "Firefox" ? id : id + ".helper") }
    ).map { name, id in (name: name, id: id, child: id + ".") }

    static func audioProcessName(_ bundleID: String) -> String? {
        let id = bundleID.lowercased()
        return audioProcessPrefixes.first { id == $0.id || id.hasPrefix($0.child) }?.name
    }

    static func browserName(windowOwner bundleID: String) -> String? {
        browsersByWindowOwner[bundleID.lowercased()]
    }
}
