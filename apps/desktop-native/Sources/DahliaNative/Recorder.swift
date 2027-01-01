@preconcurrency import AVFoundation
import CoreAudio

enum RecordingSource: String, Decodable, Sendable {
    case mic, system, both
}

struct RecordingOptions: Decodable, Sendable {
    let source: RecordingSource
    let microphone: String
    let externalEcho: Bool
    let subtitleLocale: String
    let subtitleSource: RecordingSource?
    let subtitleSegments: Int
    let translateTo: String
    var captionDetection: CaptionDetection?
}

func record(_ options: RecordingOptions) async throws {
    let source = options.source
    let journal = try? SpeechJournal(url: URL(filePath: "speech.ndjson"))
    if journal == nil {
        RecordingOutput.send(["source": source == .system ? "system" : "mic", "speechWarning": "ライブ初版を保存できません。停止後に文字起こししてください。"])
    }
    let commands = AsyncStream<CaptureInputs.Command>.makeStream()
    let recorder = Recorder(options: options, journal: journal, commands: commands.continuation)
    CaptureInputs.listen(commands.continuation)
    var inputs = CaptureInputs(source: source, microphone: options.microphone)
    var started = false
    var captionChange: Task<Void, Never>?
    try await withThrowingTaskGroup(of: Void.self) { group in
        for range in inputs.active.values { group.addTask { await recorder.capture(range) } }
        for await command in commands.stream {
            switch command {
            case let .began(range):
                inputs.began(range)
                if !started {
                    started = true
                    RecordingOutput.write(Data("ready\n".utf8))
                } else if range.resumed {
                    await recorder.captions.inputChanged(range.source, enabled: true) {
                        if let change = range.change { change.report(applied: true) }
                        else { RecordingOutput.send(["source": range.source.rawValue, "status": "resumed"]) }
                    }
                }
                range.captions.activate()
            case let .resume(source):
                if let range = inputs.resume(source) { group.addTask { await recorder.capture(range) } }
            case let .captions(request):
                captionChange?.cancel()
                captionChange = Task { await recorder.captions.change(request) }
            case let .change(change):
                do {
                    #if !DAHLIA_AUDIO_FIXTURE
                    if let uid = change.microphone, !uid.isEmpty { _ = try microphoneDevice(uid: uid) }
                    #endif
                    if let range = try inputs.change(change) { group.addTask { await recorder.capture(range) } }
                } catch { change.report(applied: false) }
            case let .stop(error):
                captionChange?.cancel()
                inputs.stop(error)
            case let .ended(range, position, warning):
                let retiring = inputs.retiring
                let next = inputs.finish(range, position: position, failed: warning != nil)
                if let warning {
                    RecordingOutput.send(["source": range.source.rawValue, "warning": warning])
                } else if let next {
                    group.addTask { await recorder.capture(next) }
                } else if let retiring, retiring.source == range.source {
                    await recorder.captions.inputChanged(range.source, enabled: false) {
                        retiring.report(applied: true)
                    }
                }
            }
            if inputs.active.isEmpty { break }
        }
        captionChange?.cancel()
        commands.continuation.finish()
        try inputs.cutoff?.persistCutoff(to: URL(filePath: "capture.end"))
        if started { RecordingOutput.write(Data("draining\n".utf8)) }
    }
    try journal?.finish()
    if !started { throw NativeError("録音を開始できませんでした。") }
}

private final class Recorder: Sendable {
    private let options: RecordingOptions
    let captions: CaptionSession
    private let commands: AsyncStream<CaptureInputs.Command>.Continuation

    init(options: RecordingOptions, journal: SpeechJournal?, commands: AsyncStream<CaptureInputs.Command>.Continuation) {
        self.options = options
        captions = CaptionSession(settings: options, journal: journal)
        self.commands = commands
    }

    func capture(_ range: CaptureInputs.Range) async {
        let name = range.source.rawValue
        let stop = range.stop
        let streams = await captions.attach(range)
        let meter = InputLevelMeter(source: name) { RecordingOutput.preview($0, stop: stop) }
        let track = RecordingTrack(name, stop: stop, captions: streams, position: range.position, meter: meter)
        func signalReady() throws {
            try stop.check()
            guard !stop.stopped else { return }
            commands.yield(.began(range))
        }
        do {
            #if DAHLIA_AUDIO_FIXTURE
            try await feedFixture(track, stop: stop, firstSystemInput: range.source == .system && !range.resumed, ready: signalReady)
            #else
            try await captureDevice(range, track: track) {
                try signalReady()
                await stop.wait()
            }
            #endif
        } catch { stop.request(error) }
        let result = track.finish()
        var warning: String?
        do {
            try stop.check()
            if !result.received { throw NativeError("音声を取得できませんでした。") }
        } catch { warning = error.localizedDescription }
        await captions.detach(range.source)
        commands.yield(.ended(range, result.position, warning))
        await streams.draft?.finish()
    }

    #if !DAHLIA_AUDIO_FIXTURE
    private func captureDevice(_ range: CaptureInputs.Range, track: RecordingTrack, during: () async throws -> Void) async throws {
        let stop = range.stop
        guard !stop.stopped else { return }
        if range.source == .system {
            try await captureSystem(track, stop: stop, during: during)
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw NativeError("システム設定でマイクへのアクセスを許可してください。")
        }
        guard !stop.stopped else { return }
        try await captureMicrophone(track, microphone: range.microphone, stop: stop, during: during) { deviceID in
            let device = try? AudioHardwareSystem.shared.devices.first { $0.id == deviceID }
            if options.externalEcho || (try? device?.transportType) == kAudioDeviceTransportTypeBuiltIn {
                track.enableEchoCancellation()
            }
        }
    }
    #endif
}
