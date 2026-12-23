@preconcurrency import AVFoundation
import CoreAudio

private func checkAudio(_ status: OSStatus) throws {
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
          hasInput(device) else { throw NativeError("指定したマイクが見つかりません。設定を確認してください。") }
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

private func observeAudioChange(_ object: AudioObjectID, selector: AudioObjectPropertySelector, stop: CaptureStop) throws -> () -> Void {
    let queue = DispatchQueue(label: "dahlia.audio-device-change")
    var address = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
    )
    let listener: AudioObjectPropertyListenerBlock = { _, _ in
        if !stop.stopped { stop.request(NativeError("Mac の出力先または音声形式が変わりました。")) }
    }
    try checkAudio(AudioObjectAddPropertyListenerBlock(object, &address, queue, listener))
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
    var callback: AudioDeviceIOProcID?
    try checkAudio(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { now, buffers, timestamp, _, _ in
        let time = timestamp.pointee.mFlags.contains(.hostTimeValid) ? timestamp.pointee : now.pointee
        system.receive(buffers, format: format, time: AVAudioTime.seconds(forHostTime: time.mHostTime))
    })
    guard let callback else { throw NativeError("Macの音声入力を開始できません。") }
    defer { AudioDeviceDestroyIOProcID(device, callback) }
    guard !stop.stopped else { return }
    try checkAudio(AudioDeviceStart(device, callback))
    defer { AudioDeviceStop(device, callback) }
    try await during()
}

func captureMicrophone(_ mic: any AudioInputSink, microphone: String, stop: CaptureStop, during: () async throws -> Void, selected: (AudioDeviceID) -> Void) async throws {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    if !microphone.isEmpty {
        let device = try microphoneDevice(uid: microphone)
        try input.auAudioUnit.setDeviceID(device.id)
    }
    selected(input.auAudioUnit.deviceID)
    let observer = stop.observe(engine)
    defer { NotificationCenter.default.removeObserver(observer) }
    let micFormat = input.outputFormat(forBus: 0)
    guard micFormat.channelCount > 0, micFormat.sampleRate > 0 else { throw NativeError("マイクが見つかりません。") }

    try stop.check()
    guard !stop.stopped else { return }
    input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, time in
        let seconds = AVAudioTime.seconds(forHostTime: time.hostTime)
        mic.receive(buffer.audioBufferList, format: buffer.format, time: seconds)
    }
    defer { input.removeTap(onBus: 0) }
    try engine.start()
    defer { engine.stop() }
    try await during()
}
