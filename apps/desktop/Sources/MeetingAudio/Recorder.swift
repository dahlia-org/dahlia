@preconcurrency import AVFoundation
import CoreAudio
import Synchronization

final class CaptureStop: Sendable {
    private let end = AsyncStream<Void>.makeStream()
    private let failure = Mutex<Error?>(nil)
    private let cutoff = Atomic<Int64>(0)
    var stopped: Bool { cutoff.load(ordering: .acquiring) != 0 }

    func persistCutoff(to url: URL) throws {
        try String(cutoff.load(ordering: .acquiring)).write(to: url, atomically: true, encoding: .utf8)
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

    func observe(_ engine: AVAudioEngine) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [self] _ in
            request(AudioError("音声デバイスの構成が変わったため、録音を中断しました。"))
        }
    }
}

/// Only the writer queue touches the file. Stop both producers before closing it.
final class Track: @unchecked Sendable {
    let name: String
    private let queue: DispatchQueue
    private let stop: CaptureStop
    private var writeFailed = false
    private let slots = DispatchSemaphore(value: 256)
    private var file: AVAudioFile?

    private let segmentSeconds: Double
    private var ordinal = 0

    init(
        _ name: String, segmentSeconds: Double = 300,
        stop: CaptureStop = CaptureStop(), queue: DispatchQueue = DispatchQueue(label: "meeting.write")
    ) {
        self.stop = stop
        self.queue = queue
        self.name = name
        self.segmentSeconds = segmentSeconds
    }

    func receive(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat, time: Double) {
        guard !stop.stopped else { return }
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = source.first, first.mDataByteSize > 0 else { return }
        let stride = format.streamDescription.pointee.mBytesPerFrame
        guard stride > 0, first.mDataByteSize.isMultiple(of: stride),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: first.mDataByteSize / stride)
        else { return stop.request(AudioError("録音形式を読み取れません。")) }
        pcm.frameLength = pcm.frameCapacity
        let target = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
        guard source.count == target.count else { return stop.request(AudioError("録音チャンネル数が変わりました。")) }
        for (src, dst) in zip(source, target) {
            guard src.mDataByteSize == dst.mDataByteSize, let from = src.mData, let destination = dst.mData else {
                return stop.request(AudioError("録音データを読み取れません。"))
            }
            memcpy(destination, from, Int(src.mDataByteSize))
        }
        guard slots.wait(timeout: .now()) == .success else { return stop.request(AudioError("音声の保存が追いつきません。")) }
        queue.async { [self] in
            defer { slots.signal() }
            guard !writeFailed else { return }
            do {
                if let current = file, Double(current.length) >= segmentSeconds * current.fileFormat.sampleRate {
                    current.close()
                    file = nil
                    ordinal += 1
                }
                if file == nil {
                    let name = ordinal == 0 ? self.name : "\(self.name)-\(ordinal)"
                    try String(time).write(to: URL(filePath: "\(name).start"), atomically: true, encoding: .utf8)
                    var settings = format.settings
                    settings[AVLinearPCMIsNonInterleaved] = false
                    file = try AVAudioFile(
                        forWriting: URL(filePath: "\(name).caf"),
                        settings: settings,
                        commonFormat: format.commonFormat,
                        interleaved: format.isInterleaved
                    )
                }
                try file?.write(from: pcm)
            } catch {
                file = nil
                writeFailed = true
                stop.request(error)
            }
        }
    }

    func finish() -> Bool {
        queue.sync {
            defer { file = nil }
            return file != nil
        }
    }
}

func checkAudio(_ status: OSStatus) throws {
    if status == kAudioHardwareIllegalOperationError {
        throw AudioError("Macの音声を取得できません（\(status)）。システム設定の「画面収録とシステムオーディオ録音」で、システムオーディオの録音を許可してアプリを再起動してください。")
    }
    guard status == noErr else { throw AudioError("Macの音声入力を初期化できません（\(status)）。出力デバイスを確認してください。") }
}

func record() async throws {
    guard await AVCaptureDevice.requestAccess(for: .audio) else {
        throw AudioError("システム設定 → プライバシーとセキュリティ → マイクでアクセスを許可してください。")
    }
    let stop = CaptureStop()
    let mic = Track("mic", stop: stop)
    let system = Track("system", stop: stop)
    do {
        try await capture(mic: mic, system: system, stop: stop)
    } catch {
        stop.request(error)
    }
    _ = system.finish()
    let receivedMic = mic.finish()
    try stop.check()
    guard receivedMic else { throw AudioError("マイクの音声を取得できませんでした。") }
}

private func tapFormat(_ tap: AudioObjectID) throws -> AVAudioFormat {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioTapPropertyFormat,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var stream = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout.size(ofValue: stream))
    try checkAudio(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &stream))
    guard let format = AVAudioFormat(streamDescription: &stream) else { throw AudioError("Macの音声形式を取得できません。") }
    return format
}

private func capture(mic: Track, system: Track, stop: CaptureStop) async throws {
    let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    description.name = "Dahlia Bun"
    description.isPrivate = true
    description.muteBehavior = .unmuted
    var tap = AudioObjectID(kAudioObjectUnknown)
    try checkAudio(AudioHardwareCreateProcessTap(description, &tap))
    defer { AudioHardwareDestroyProcessTap(tap) }

    let format = try tapFormat(tap)

    let properties: [String: Any] = [
        kAudioAggregateDeviceNameKey: description.name,
        kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceTapAutoStartKey: false,
        kAudioAggregateDeviceTapListKey: [[
            kAudioSubTapUIDKey: description.uuid.uuidString,
            kAudioSubTapDriftCompensationKey: true,
        ]],
    ]
    var device = AudioObjectID(kAudioObjectUnknown)
    try checkAudio(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
    defer { AudioHardwareDestroyAggregateDevice(device) }
    var callback: AudioDeviceIOProcID?
    try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { now, buffers, timestamp, _, _ in
        let time = timestamp.pointee.mFlags.contains(.hostTimeValid) ? timestamp.pointee : now.pointee
        system.receive(buffers, format: format, time: AVAudioTime.seconds(forHostTime: time.mHostTime))
    })
    guard let callback else { throw AudioError("Macの音声入力を開始できません。") }
    defer { AudioDeviceDestroyIOProcID(device, callback) }
    try checkAudio(AudioDeviceStart(device, callback))
    defer { AudioDeviceStop(device, callback) }

    let engine = AVAudioEngine()
    let observer = stop.observe(engine)
    defer { NotificationCenter.default.removeObserver(observer) }
    let input = engine.inputNode
    let micFormat = input.outputFormat(forBus: 0)
    guard micFormat.channelCount > 0, micFormat.sampleRate > 0 else { throw AudioError("マイクが見つかりません。") }

    try stop.check()
    input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, time in
        let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
        mic.receive(buffer.audioBufferList, format: buffer.format, time: seconds)
    }
    defer { input.removeTap(onBus: 0) }
    try engine.start()
    defer { engine.stop() }
    try stop.check()
    FileHandle.standardOutput.write(Data("ready\n".utf8))
    // The one-shot helper may exit on device failure while stdin is still open.
    DispatchQueue.global().async {
        do {
            _ = try FileHandle.standardInput.read(upToCount: 1)
            stop.request()
        } catch {
            stop.request(error)
        }
    }
    await stop.wait()
    try stop.persistCutoff(to: URL(filePath: "capture.end"))
}
