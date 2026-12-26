import Testing
@testable import DahliaNative

@Test func audioUsageCombinesHelpersAndDoesNotExposeUnrecognizedNames() {
    var usage = AudioUsage()
    usage.include("com.google.Chrome.helper.renderer", input: true, output: false)
    usage.include("com.google.Chrome.helper", input: true, output: true)
    usage.include("us.zoom.xos", input: false, output: false)
    usage.include("com.private.app", input: false, output: true)
    usage.include(nil, input: false, output: true)
    #expect(usage.input == ["Chrome"])
    #expect(usage.output == ["Chrome", "other"])
}

@Test func matchesOnlyRecognizableAudioOwners() {
    #expect(AudioApps.audioProcessName("com.google.Chrome.helper.renderer") == "Chrome")
    #expect(AudioApps.audioProcessName("com.google.chrome") == nil)
    #expect(AudioApps.audioProcessName("com.google.Chrome.app.meet") == "Chrome")
    #expect(AudioApps.audioProcessName("com.google.Chrome.helperfake") == nil)
    #expect(AudioApps.audioProcessName("org.mozilla.firefox") == "Firefox")
    #expect(AudioApps.audioProcessName("org.mozilla.firefox.plugin") == "Firefox")
    #expect(AudioApps.audioProcessName("com.microsoft.teams2.call") == "Teams")
    #expect(AudioApps.audioProcessName("com.microsoft.teams20") == nil)
    #expect(AudioApps.audioProcessName("com.apple.WebKit.GPU") == nil)
    #expect(AudioApps.audioProcessName("us.zoom.caphost") == "Zoom")
    #expect(AudioApps.audioProcessName("us.zoom.xosfake") == nil)
    #expect(CallActivity.isMeetingWindowTitle("Meet - abc-defg-hij"))
    #expect(!CallActivity.isMeetingWindowTitle("Inbox"))
}

@Test func matchesBrowserWindowOwnersExactly() {
    #expect(AudioApps.browserName(windowOwner: "com.google.Chrome") == "Chrome")
    #expect(AudioApps.browserName(windowOwner: "org.mozilla.firefox") == "Firefox")
    #expect(AudioApps.browserName(windowOwner: "com.google.chrome.helper") == nil)
    #expect(AudioApps.browserName(windowOwner: "com.google.chrome.app.meet") == nil)
    #expect(AudioApps.browserName(windowOwner: "us.zoom.xos") == nil)
}
