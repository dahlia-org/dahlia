import Foundation

private func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(error is SpeechStalled ? 2 : 1)
}

@main
enum DahliaNative {
    static func main() async {
        do {
            let arguments = CommandLine.arguments.dropFirst()
            let option = arguments.dropFirst().first
            switch arguments.first {
            #if DAHLIA_AUDIO_FIXTURE
                case "fixture-check": print("synthetic-only")
            #endif
            case "agent-view": try AgentPreview.run()
            case "model-key-accounts":
                try FileHandle.standardOutput.write(JSONEncoder().encode(ModelKeyAccounts.names(profile: option)))
            case "chat-file":
                let request = try JSONDecoder().decode(ChatFileRequest.self, from: FileHandle.standardInput.readDataToEndOfFile())
                try FileHandle.standardOutput.write(JSONEncoder().encode(request.perform()))
            case "caption-overlay": CaptionOverlay.run()
            case "meeting-notice": MeetingNoticePanel.run()
            case "speech-locales":
                try await FileHandle.standardOutput.write(JSONEncoder().encode(SpeechLocaleCatalog.load()))
            case "caption-languages":
                let request = try JSONDecoder().decode(CaptionLanguages.self, from: Data((option ?? "").utf8))
                try await FileHandle.standardOutput.write(JSONEncoder().encode(request.status()))
            case "trash-agent-home":
                let request = try JSONDecoder().decode(AgentTrash.self, from: FileHandle.standardInput.readDataToEndOfFile())
                try FileHandle.standardOutput.write(JSONEncoder().encode(request.move()))
            case "pack-backup": try BackupArchive(directory: .currentDirectory()).pack()
            case "unpack-backup": try BackupArchive(directory: .currentDirectory()).unpack()
            case "pack-agent":
                let files = try JSONDecoder().decode([String: Data].self, from: FileHandle.standardInput.readDataToEndOfFile())
                try AgentArchive(directory: .currentDirectory()).pack(files)
            case "unpack-agent":
                let files = try AgentArchive(directory: .currentDirectory()).unpack()
                try FileHandle.standardOutput.write(JSONEncoder().encode(files))
            case "copy-summary":
                let data = FileHandle.standardInput.readDataToEndOfFile()
                try JSONDecoder().decode(SummaryClipboard.self, from: data).write()
            case "permissions":
                let permissions = try await DevicePermissions.read(request: option)
                try FileHandle.standardOutput.write(JSONEncoder().encode(permissions))
            case "windows": try await FileHandle.standardOutput.write(JSONEncoder().encode(captureWindows()))
            case "watch-screen": try await watchScreen(option ?? "")
            case "screenshot":
                let mode = try Screenshot.Mode(Array(arguments.dropFirst()))
                let result = try Screenshot.process(FileHandle.standardInput.readDataToEndOfFile(), mode: mode)
                try FileHandle.standardOutput.write(JSONEncoder().encode(result))
            case "test-microphone":
                let request = try JSONDecoder().decode(MicrophoneTest.self, from: Data((option ?? "").utf8))
                try await request.run()
            case "record": try await record(JSONDecoder().decode(RecordingOptions.self, from: Data((option ?? "").utf8)))
            case "activity": try observeAudio { try CallActivity.sample(checkWindows: option == "stop") }
            case "audio-usage": try observeAudio(AudioUsage.sample)
            case "microphones": try FileHandle.standardOutput.write(JSONEncoder().encode(microphones()))
            case "set-input-volume":
                let data = FileHandle.standardInput.readDataToEndOfFile()
                try InputVolume.write(JSONDecoder().decode(InputVolumeChange.self, from: data))
            case "play": try await play(offset: Double(option ?? "0") ?? -1)
            case "calendar-list":
                try await FileHandle.standardOutput.write(JSONEncoder().encode(availableCalendars()))
            case "calendar-preview", "calendar-commit":
                try handleCalendarMutation(commit: arguments.first == "calendar-commit")
            case "calendar", "calendar-selected":
                let window = try CalendarWindow(arguments: Array(arguments.dropFirst()))
                let selection = arguments.first == "calendar-selected"
                    ? try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile()) : nil
                let page = try await upcomingEvents(in: window, selection: selection)
                try FileHandle.standardOutput.write(JSONEncoder().encode(page))
            case "meeting-applications":
                try FileHandle.standardOutput.write(JSONEncoder().encode(MeetingApplication.installed()))
            case "open-meeting", "follow-meeting":
                try await handleMeetingLink(follow: arguments.first == "follow-meeting")
            case "transcribe":
                let batch = try BatchTranscription(
                    locale: Locale(identifier: option ?? "ja-JP"), stallMinutes: Int(arguments.dropFirst(2).first ?? "1") ?? 0
                )
                let detection = try arguments.dropFirst(3).first.map {
                    try JSONDecoder().decode(LanguageDetectionOptions.self, from: Data($0.utf8))
                }
                try await FileHandle.standardOutput.write(JSONEncoder().encode(batch.transcribe(detection: detection)))
            default: throw NativeError("Unknown DahliaNative command")
            }
        } catch { fail(error) }
    }

    @MainActor
    private static func handleMeetingLink(follow: Bool) async throws {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let request = try JSONDecoder().decode(OpenMeetingLink.self, from: data)
        if follow {
            try await followMeetingLink(request)
        } else {
            try await FileHandle.standardOutput.write(JSONEncoder().encode(request.open()))
        }
    }
}
