package struct MeetingAudioMonitoringPolicy {
    package let shouldMonitorProcesses: Bool
    package let shouldScanBrowserWindows: Bool

    package init(
        startNotificationsEnabled: Bool,
        automaticStopEnabled: Bool,
        isRecording: Bool
    ) {
        shouldScanBrowserWindows = automaticStopEnabled && isRecording
        shouldMonitorProcesses = (startNotificationsEnabled && !isRecording) || shouldScanBrowserWindows
    }
}
