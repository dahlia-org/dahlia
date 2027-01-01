@preconcurrency import AVFoundation
import CoreAudio
import Synchronization

struct MicrophoneTest: Decodable {
    let microphone: String
    let locale: String

    func run() async throws {
        let stop = CaptureStop()
        DispatchQueue.global().async {
            _ = try? FileHandle.standardInput.read(upToCount: 1)
            stop.request()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { stop.request() }
        #if !DAHLIA_AUDIO_FIXTURE
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            RecordingOutput.send(["failure": "permission"])
            return
        }
        #endif
        guard !stop.stopped else { return }
        let input = MicrophoneTestInput(stop: stop)
        let meter = Task { await input.measure { RecordingOutput.preview($0, stop: stop) } }
        let recognition = Task { await input.recognize(locale: Locale(identifier: locale)) }
        defer {
            stop.request()
            input.finish()
            meter.cancel()
            recognition.cancel()
        }
        #if DAHLIA_AUDIO_FIXTURE
        try await feedFixture(input, stop: stop) { RecordingOutput.send(["device": "Synthetic microphone"]) }
        #else
        try await captureMicrophone(input, microphone: microphone, stop: stop, during: { await stop.wait() }) { deviceID in
            let device = try? AudioHardwareSystem.shared.devices.first { $0.id == deviceID }
            if let name = try? device?.name { RecordingOutput.send(["device": name]) }
        }
        #endif
        try stop.check()
    }
}

final class MicrophoneTestInput: AudioInputSink {
    struct Measurement: Encodable, Sendable {
        let buffers: Int
        let sampleRate: Double
        let levels: [Int]
        let latencyMs: Int?
    }

    private struct Sample: Sendable {
        let pcm: AVAudioPCMBuffer
        let index: Int
        let latencyMs: Int?
    }

    private let stop: CaptureStop
    private let count = Atomic(0)
    private let latest = AsyncStream<Sample>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private let speech = AsyncStream<LiveCaptions.Packet>.makeStream(bufferingPolicy: .bufferingOldest(64))

    init(stop: CaptureStop) { self.stop = stop }

    func receive(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat, time: Double) {
        guard !stop.stopped else { return }
        do {
            guard let pcm = try copyPCM(input, format: format) else { return }
            let latency = (ProcessInfo.processInfo.systemUptime - time) * 1000
            let index = count.wrappingAdd(1, ordering: .relaxed).newValue
            latest.continuation.yield(Sample(pcm: pcm, index: index, latencyMs: latency >= 0 ? Int(exactly: latency.rounded()) : nil))
            if case .dropped = speech.continuation.yield(.init(pcm)) {
                speech.continuation.finish()
                RecordingOutput.preview(["recognition": "interrupted"], stop: stop)
            }
        } catch { stop.request(error) }
    }

    func measure(publish: @Sendable (Measurement) -> Void) async {
        for await sample in latest.stream {
            guard !stop.stopped, !Task.isCancelled else { return }
            let levels = AudioLevelCalculator.normalizedLevels(in: sample.pcm).map { Int(($0 * 100).rounded()) }
            publish(Measurement(buffers: sample.index, sampleRate: sample.pcm.format.sampleRate,
                                levels: levels, latencyMs: sample.latencyMs))
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func recognize(locale: Locale) async {
        defer { speech.continuation.finish() }
        let projection = CaptionProjection(segments: 3)
        projection.select("test")
        do {
            try await LiveCaptions.recognize(speech.stream, locale: locale, prepared: { [stop] format, _ in
                RecordingOutput.preview(["recognitionRate": format.sampleRate, "recognitionChannels": Double(format.channelCount)], stop: stop)
            }) { [stop] text, final, _, _ in
                guard let preview = projection.receive(text, final: final) else { return }
                RecordingOutput.preview(["text": preview.text], stop: stop)
            }
        } catch { RecordingOutput.preview(["recognition": "unavailable"], stop: stop) }
    }

    func finish() {
        latest.continuation.finish()
        speech.continuation.finish()
    }
}
