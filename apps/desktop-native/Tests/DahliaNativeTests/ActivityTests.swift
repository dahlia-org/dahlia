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
    #expect(CallActivity.context("com.google.Chrome.helper.renderer") == "Chrome")
    #expect(CallActivity.context("com.google.chrome") == nil)
    #expect(CallActivity.context("com.apple.WebKit.GPU") == nil)
    #expect(CallActivity.context("us.zoom.caphost") == "Zoom")
    #expect(CallActivity.context("us.zoom.xosfake") == nil)
    #expect(CallActivity.meetingWindow("Meet - abc-defg-hij"))
    #expect(!CallActivity.meetingWindow("Inbox"))
}
