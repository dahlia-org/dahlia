@preconcurrency import AVFoundation
import CoreAudio
import Synchronization

private let microphoneUnavailable = NativeError("指定したマイクが見つかりません。設定を確認してください。")

private func checkAudio(_ status: OSStatus, microphone: Bool = false) throws {
    if microphone, status != noErr { throw microphoneUnavailable }
    if status == kAudioHardwareIllegalOperationError {
        throw NativeError("Macの音声を取得できません（\(status)）。システム設定の「画面収録とシステムオーディオ録音」で、システムオーディオの録音を許可してアプリを再起動してください。")
    }
    guard status == noErr else { throw NativeError("Macの音声入力を初期化できません（\(status)）。出力デバイスを確認してください。") }
}

func hasInput(_ device: AudioHardwareDevice) -> Bool {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    return AudioObjectGetPropertyDataSize(device.id, &address, 0, nil, &size) == noErr && size > 0
}

func microphoneDevice(uid: String) throws -> AudioHardwareDevice {
    guard let device = try AudioHardwareSystem.shared.devices.first(where: { (try? $0.uid) == uid }),
          hasInput(device) else { throw microphoneUnavailable }
    return device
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
    guard let format = AVAudioFormat(streamDescription: &stream) else { throw NativeError("Macの音声形式を取得できません。") }
    return format
}

private func observeAudioChange(
    _ object: AudioObjectID, selector: AudioObjectPropertySelector, stop: CaptureStop,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, microphoneChanged: (@Sendable () -> Void)? = nil
) throws -> () -> Void {
    let queue = DispatchQueue(label: "dahlia.audio-device-change")
    var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain
    )
    let listener: AudioObjectPropertyListenerBlock = { _, _ in
        guard !stop.stopped else { return }
        if let microphoneChanged { microphoneChanged() }
        else { stop.request(NativeError("Mac の出力先または音声形式が変わりました。")) }
    }
    try checkAudio(AudioObjectAddPropertyListenerBlock(object, &address, queue, listener), microphone: microphoneChanged != nil)
    return { _ = AudioObjectRemovePropertyListenerBlock(object, &address, queue, listener) }
}

func captureSystem(_ system: RecordingTrack, stop: CaptureStop, during: () async throws -> Void) async throws {
    let removeOutputListener = try observeAudioChange(
        AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyDefaultOutputDevice, stop: stop
    )
    defer { removeOutputListener() }
    let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
    description.name = "Dahlia Bun"
    description.isPrivate = true
    description.muteBehavior = .unmuted
    var tap = AudioObjectID(kAudioObjectUnknown)
    try checkAudio(AudioHardwareCreateProcessTap(description, &tap))
    defer { AudioHardwareDestroyProcessTap(tap) }

    let removeFormatListener = try observeAudioChange(tap, selector: kAudioTapPropertyFormat, stop: stop)
    defer { removeFormatListener() }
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
    try await captureDeviceAudio(device, format: format, sink: system, microphone: false, stop: stop, during: during)
}

private func captureDeviceAudio(
    _ device: AudioDeviceID, format: AVAudioFormat, sink: any AudioInputSink,
    microphone: Bool, stop: CaptureStop, during: () async throws -> Void
) async throws {
    var callback: AudioDeviceIOProcID?
    try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { now, buffers, timestamp, _, _ in
        let time = timestamp.pointee.mFlags.contains(.hostTimeValid) ? timestamp.pointee : now.pointee
        sink.receive(buffers, format: format, time: AVAudioTime.seconds(forHostTime: time.mHostTime))
    }, microphone: microphone)
    guard let callback else { throw microphone ? microphoneUnavailable : NativeError("Macの音声入力を開始できません。") }
    defer { AudioDeviceDestroyIOProcID(device, callback) }
    guard !stop.stopped else { return }
    try checkAudio(AudioDeviceStart(device, callback), microphone: microphone)
    defer { AudioDeviceStop(device, callback) }
    try await during()
}

struct MicrophoneRoute: Equatable, Sendable {
    let device: AudioDeviceID
    let stream: AudioStreamID
    let format: AVAudioFormat

    func check(_ current: MicrophoneRoute?, stop: CaptureStop) {
        if current != self { stop.request(NativeError("音声デバイスの構成が変わったため、録音を中断しました。")) }
    }

    static func read(_ device: AudioHardwareDevice) throws -> Self? {
        let inputs = try device.streams.filter { try $0.direction == .input }
        guard try device.isAlive, let stream = inputs.first else { throw microphoneUnavailable }
        guard inputs.count == 1 else { return nil }
        var description = try stream.virtualFormat
        guard description.mSampleRate > 0, description.mChannelsPerFrame > 0,
              let format = AVAudioFormat(streamDescription: &description) else {
            throw microphoneUnavailable
        }
        return Self(device: device.id, stream: stream.id, format: format)
    }
}

private func captureSelectedMicrophone(
    _ mic: any AudioInputSink, uid: String, route: MicrophoneRoute, stop: CaptureStop, during: () async throws -> Void
) async throws {
    let checkRoute: @Sendable () -> Void = {
        route.check(try? MicrophoneRoute.read(microphoneDevice(uid: uid)), stop: stop)
    }
    let removeDevices = try observeAudioChange(
        AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyDevices, stop: stop, microphoneChanged: checkRoute
    )
    defer { removeDevices() }
    let removeAlive = try observeAudioChange(
        route.device, selector: kAudioDevicePropertyDeviceIsAlive, stop: stop, microphoneChanged: checkRoute
    )
    defer { removeAlive() }
    let removeStreams = try observeAudioChange(
        route.device, selector: kAudioDevicePropertyStreams, stop: stop,
        scope: kAudioDevicePropertyScopeInput, microphoneChanged: checkRoute
    )
    defer { removeStreams() }
    let removeFormat = try observeAudioChange(
        route.stream, selector: kAudioStreamPropertyVirtualFormat, stop: stop, microphoneChanged: checkRoute
    )
    defer { removeFormat() }
    checkRoute()
    try stop.check()
    try await captureDeviceAudio(route.device, format: route.format, sink: mic, microphone: true, stop: stop, during: during)
}

// setDeviceID can post one delayed configuration change after the engine starts.
final class MicrophoneSwitch: Sendable {
    private let pending = Atomic(true)
    private let device: AudioDeviceID
    private let format: AVAudioFormat

    init(device: AudioDeviceID, format: AVAudioFormat) {
        self.device = device
        self.format = format
    }

    func receivedAudio() {
        pending.store(false, ordering: .releasing)
    }

    func acceptsChange(running: Bool, input: () -> (device: AudioDeviceID, format: AVAudioFormat)) -> Bool {
        guard running, pending.exchange(false, ordering: .acquiring) else { return false }
        let current = input()
        return current.device == device && current.format == format
    }
}

func captureMicrophone(_ mic: any AudioInputSink, microphone: String, stop: CaptureStop, during: () async throws -> Void, selected: (AudioDeviceID) -> Void) async throws {
    // Bind directly to one input stream. AVAudioEngine also tracks unrelated default-device changes.
    let device = microphone.isEmpty ? nil : try microphoneDevice(uid: microphone)
    if let device, let route = try MicrophoneRoute.read(device) {
        selected(device.id)
        return try await captureSelectedMicrophone(mic, uid: microphone, route: route, stop: stop, during: during)
    }
    // Keep the system route and multi-stream channel mapping under AVAudioEngine.
    let engine = AVAudioEngine()
    let input = engine.inputNode
    var switchedDevice: AudioDeviceID?
    if let device {
        if device.id != input.auAudioUnit.deviceID { switchedDevice = device.id }
        try input.auAudioUnit.setDeviceID(device.id)
        guard input.auAudioUnit.deviceID == device.id else {
            throw microphoneUnavailable
        }
    }
    selected(input.auAudioUnit.deviceID)
    let micFormat = input.outputFormat(forBus: 0)
    guard micFormat.channelCount > 0, micFormat.sampleRate > 0 else { throw NativeError("マイクが見つかりません。") }
    let deviceSwitch = switchedDevice.map { MicrophoneSwitch(device: $0, format: micFormat) }
    let observer = stop.observe(engine, deviceSwitch: deviceSwitch)
    defer { NotificationCenter.default.removeObserver(observer) }

    try stop.check()
    guard !stop.stopped else { return }
    input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, time in
        deviceSwitch?.receivedAudio()
        let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
        mic.receive(buffer.audioBufferList, format: buffer.format, time: seconds)
    }
    defer { input.removeTap(onBus: 0) }
    try engine.start()
    defer { engine.stop() }
    try await during()
}
