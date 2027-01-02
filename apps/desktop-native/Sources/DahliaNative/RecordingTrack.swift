@preconcurrency import AVFoundation
import Synchronization

final class CaptureStop: Sendable {
    private let end = AsyncStream<Void>.makeStream()
    private let failure = Mutex<Error?>(nil)
    private let cutoff = Atomic<Int64>(0)
    var ended: Int64 { cutoff.load(ordering: .acquiring) }
    var stopped: Bool { ended != 0 }

    func persistCutoff(to url: URL) throws {
        try String(ended).write(to: url, atomically: true, encoding: .utf8)
    }

    func request(_ error: Error? = nil) {
        if let error { failure.withLock { if $0 == nil { $0 = error } } }
        let time = Int64(Date().timeIntervalSince1970 * 1000)
        _ = cutoff.compareExchange(expected: 0, desired: time, ordering: .releasing)
        end.continuation.finish()
    }

    func wait() async {
        for await _ in end.stream {}
    }

    func check() throws {
        if let error = failure.withLock({ $0 }) { throw error }
    }

    func observe(_ engine: AVAudioEngine, deviceSwitch: MicrophoneSwitch? = nil) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [self] notification in
            if let deviceSwitch, let engine = notification.object as? AVAudioEngine,
               deviceSwitch.acceptsChange(running: engine.isRunning, input: {
                   (engine.inputNode.auAudioUnit.deviceID, engine.inputNode.outputFormat(forBus: 0))
               }) { return }
            request(NativeError("音声デバイスの構成が変わったため、録音を中断しました。"))
        }
    }
}

struct RecordingPosition: Sendable {
    private(set) var nextOrdinal = 0
    private(set) var origin: Double?

    mutating func open(_ source: String, format: AVAudioFormat, time: Double) throws -> AVAudioFile {
        let name = nextOrdinal == 0 ? source : "\(source)-\(nextOrdinal)"
        let audio = URL(filePath: "\(name).caf")
        let timestamp = URL(filePath: "\(name).start")
        guard time.isFinite, !FileManager.default.fileExists(atPath: audio.path) else {
            throw NativeError("新しい録音区間を作成できません。")
        }
        try Data(String(time).utf8).write(to: timestamp, options: .withoutOverwriting)
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        let file = try AVAudioFile(
            forWriting: audio, settings: settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved
        )
        nextOrdinal += 1
        if origin == nil { origin = time }
        return file
    }
}

/// Only the writer queue touches the file. Stop its producer before closing it.
final class RecordingTrack: AudioInputSink, @unchecked Sendable {
    let name: String
    private let queue: DispatchQueue
    private let stop: CaptureStop
    private var writeFailed = false
    private let slots = DispatchSemaphore(value: 256)
    private var file: AVAudioFile?
    private let captions: TrackCaptions?
    private let meter: InputLevelMeter?

    private let segmentSeconds: Double
    private var position: RecordingPosition
    private var firstBuffer = true
    private var echoCancellation = false

    init(
        _ name: String, segmentSeconds: Double = 300,
        stop: CaptureStop = CaptureStop(), queue: DispatchQueue = DispatchQueue(label: "meeting.write"),
        captions: TrackCaptions? = nil, position: RecordingPosition = RecordingPosition(), meter: InputLevelMeter? = nil
    ) {
        self.position = position
        self.captions = captions
        self.meter = meter
        self.stop = stop
        self.queue = queue
        self.name = name
        self.segmentSeconds = segmentSeconds
    }

    func enableEchoCancellation() {
        queue.async { [self] in echoCancellation = true }
    }

    func receive(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat, time: Double) {
        guard !stop.stopped else { return }
        let generation = captions?.captureGeneration
        let pcm: AVAudioPCMBuffer
        do {
            guard let copy = try copyPCM(input, format: format) else { return }
            pcm = copy
        } catch { return stop.request(error) }
        guard slots.wait(timeout: .now()) == .success else { return stop.request(NativeError("音声の保存が追いつきません。")) }
        queue.async { [self] in
            defer { slots.signal() }
            guard !writeFailed else { return }
            do {
                if let current = file, Double(current.length) >= segmentSeconds * current.fileFormat.sampleRate {
                    current.close()
                    file = nil
                }
                if file == nil {
                    file = try position.open(name, format: format, time: time)
                    if echoCancellation, let file {
                        try? Data().write(to: file.url.deletingPathExtension().appendingPathExtension("echo"), options: .withoutOverwriting)
                    }
                    if firstBuffer, let origin = position.origin {
                        captions?.draft?.align(start: time, origin: origin)
                        firstBuffer = false
                    }
                }
                try file?.write(from: pcm)
                if let generation { captions?.submit(pcm, captured: generation) }
                meter?.submit(pcm)
            } catch {
                file = nil
                writeFailed = true
                stop.request(error)
            }
        }
    }

    func finish() -> (received: Bool, position: RecordingPosition) {
        meter?.cancel()
        return queue.sync {
            defer { file = nil }
            return (file != nil, position)
        }
    }
}
