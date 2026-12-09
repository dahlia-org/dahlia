import AudioToolbox
@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import DahliaFoundation
import Foundation
import os

/// 入力専用 CoreAudio HAL (`kAudioUnitSubType_HALOutput`) のライフサイクルと
/// デバイス切断・サンプルレート変更監視を所有する。
///
/// 出力バスを開かず、VoiceProcessingIO を使わず、ハードウェアフォーマットも書き換えない。
final class CoreAudioMicrophoneInputUnit: @unchecked Sendable {
    private static let logger = AppLogger(category: "CoreAudioMicrophoneInputUnit")
    private static let maxConsecutiveRenderErrors = 10

    private struct ActiveUnit {
        let audioUnit: AudioUnit
        let renderContext: Unmanaged<MicrophoneRenderContext>
        let deviceID: AudioDeviceID
    }

    private let audioQueue: DispatchQueue
    private let controlQueue = DispatchQueue(label: "com.dahlia.microphone-capture.unit-control", qos: .userInitiated)
    private let onBuffer: @Sendable (HostTimedAudioBuffer) -> Void
    private let onFailure: @Sendable (Error) -> Void

    // Confined to `controlQueue`.
    private var activeUnit: ActiveUnit?
    private var deviceAliveListener: AudioObjectPropertyListenerBlock?
    private var deviceSampleRateListener: AudioObjectPropertyListenerBlock?
    private var observedDeviceID: AudioDeviceID?
    private var isStopped = false

    init(
        audioQueue: DispatchQueue,
        onBuffer: @escaping @Sendable (HostTimedAudioBuffer) -> Void,
        onFailure: @escaping @Sendable (Error) -> Void
    ) {
        self.audioQueue = audioQueue
        self.onBuffer = onBuffer
        self.onFailure = onFailure
    }

    func start(deviceID: AudioDeviceID) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            controlQueue.async { [weak self] in
                guard let self, !self.isStopped else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                do {
                    let formatDescription = try self.createAndStartUnitLocked(deviceID: deviceID)
                    self.installDeviceListenersLocked(deviceID: deviceID)
                    continuation.resume(returning: formatDescription)
                } catch {
                    self.removeDeviceListenersLocked()
                    self.teardownUnitLocked()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            controlQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.isStopped = true
                self.removeDeviceListenersLocked()
                self.teardownUnitLocked()
                continuation.resume()
            }
        }
    }

    private func createAndStartUnitLocked(deviceID: AudioDeviceID) throws -> String {
        let unit = try makeHALOutputUnit()
        var retainedContext: Unmanaged<MicrophoneRenderContext>?
        do {
            try configureInputOnly(unit: unit, deviceID: deviceID)
            let (hardwareDescription, clientFormat) = try configureClientFormat(unit: unit)
            raiseMaximumFramesPerSliceIfNeeded(unit: unit)

            let context = MicrophoneRenderContext(
                audioUnit: unit,
                clientFormat: clientFormat,
                audioQueue: audioQueue,
                maxConsecutiveErrors: Self.maxConsecutiveRenderErrors,
                onBuffer: onBuffer,
                onRenderFailure: { [weak self] status in
                    Self.logger.error("AUHAL render repeatedly failed; osStatus=\(status)")
                    self?.onFailure(AudioCaptureError.microphoneDeviceUnavailable)
                }
            )
            let unmanagedContext = Unmanaged.passRetained(context)
            retainedContext = unmanagedContext

            var callbackStruct = AURenderCallbackStruct(
                inputProc: Self.inputRenderCallback,
                inputProcRefCon: unmanagedContext.toOpaque()
            )
            try checkStatus(AudioUnitSetProperty(
                unit,
                kAudioOutputUnitProperty_SetInputCallback,
                kAudioUnitScope_Global,
                0,
                &callbackStruct,
                UInt32(MemoryLayout<AURenderCallbackStruct>.size)
            ))
            try checkStatus(AudioUnitInitialize(unit))
            try checkStatus(AudioOutputUnitStart(unit))

            activeUnit = ActiveUnit(audioUnit: unit, renderContext: unmanagedContext, deviceID: deviceID)
            return hardwareDescription
        } catch {
            _ = AudioOutputUnitStop(unit)
            _ = AudioUnitUninitialize(unit)
            _ = AudioComponentInstanceDispose(unit)
            retainedContext?.release()
            throw error
        }
    }

    private func makeHALOutputUnit() throws -> AudioUnit {
        var componentDescription = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &componentDescription) else {
            throw AudioCaptureError.microphoneDeviceUnavailable
        }
        var rawUnit: AudioUnit?
        guard AudioComponentInstanceNew(component, &rawUnit) == noErr, let unit = rawUnit else {
            throw AudioCaptureError.microphoneDeviceUnavailable
        }
        return unit
    }

    private func configureInputOnly(unit: AudioUnit, deviceID: AudioDeviceID) throws {
        // Configure strictly input-only AUHAL so output hardware and VoiceProcessingIO are never opened.
        var enableInput: UInt32 = 1
        try checkStatus(AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Input,
            1,
            &enableInput,
            UInt32(MemoryLayout<UInt32>.size)
        ))
        var enableOutput: UInt32 = 0
        try checkStatus(AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_EnableIO,
            kAudioUnitScope_Output,
            0,
            &enableOutput,
            UInt32(MemoryLayout<UInt32>.size)
        ))
        var mutableDeviceID = deviceID
        try checkStatus(AudioUnitSetProperty(
            unit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &mutableDeviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        ))
    }

    private func configureClientFormat(unit: AudioUnit) throws -> (String, AVAudioFormat) {
        // Read the device's current format without mutating physical hardware properties.
        var hardwareASBD = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try checkStatus(AudioUnitGetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Input,
            1,
            &hardwareASBD,
            &asbdSize
        ))
        guard hardwareASBD.mSampleRate > 0, hardwareASBD.mChannelsPerFrame > 0 else {
            throw AudioCaptureError.invalidHardwareFormat
        }

        var clientASBD = CoreAudioPCMFormat.makeClientFloatFormat(matching: hardwareASBD)
        try checkStatus(AudioUnitSetProperty(
            unit,
            kAudioUnitProperty_StreamFormat,
            kAudioUnitScope_Output,
            1,
            &clientASBD,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        ))
        guard let clientFormat = CoreAudioPCMFormat.makeFormat(from: clientASBD) else {
            throw AudioCaptureError.invalidHardwareFormat
        }

        let hardwareDescription = CoreAudioPCMFormat.makeFormat(from: hardwareASBD)?.diagnosticDescription
            ?? "\(Int(hardwareASBD.mSampleRate)) Hz, \(hardwareASBD.mChannelsPerFrame) ch"
        return (hardwareDescription, clientFormat)
    }

    private func raiseMaximumFramesPerSliceIfNeeded(unit: AudioUnit) {
        var maxFrames: UInt32 = 0
        var maxFramesSize = UInt32(MemoryLayout<UInt32>.size)
        if AudioUnitGetProperty(
            unit,
            kAudioUnitProperty_MaximumFramesPerSlice,
            kAudioUnitScope_Global,
            0,
            &maxFrames,
            &maxFramesSize
        ) == noErr, maxFrames < 4096 {
            var targetMaxFrames: UInt32 = 4096
            _ = AudioUnitSetProperty(
                unit,
                kAudioUnitProperty_MaximumFramesPerSlice,
                kAudioUnitScope_Global,
                0,
                &targetMaxFrames,
                UInt32(MemoryLayout<UInt32>.size)
            )
        }
    }

    private func teardownUnitLocked() {
        guard let unit = activeUnit else { return }
        activeUnit = nil
        unit.renderContext.takeUnretainedValue().deactivate()
        _ = AudioOutputUnitStop(unit.audioUnit)
        _ = AudioUnitUninitialize(unit.audioUnit)
        _ = AudioComponentInstanceDispose(unit.audioUnit)
        unit.renderContext.release()
    }

    private func installDeviceListenersLocked(deviceID: AudioDeviceID) {
        removeDeviceListenersLocked()
        observedDeviceID = deviceID

        var aliveAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let aliveBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDeviceAliveChanged(deviceID: deviceID)
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddress, controlQueue, aliveBlock) == noErr {
            deviceAliveListener = aliveBlock
        }

        var rateAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let rateBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDeviceSampleRateChanged(deviceID: deviceID)
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &rateAddress, controlQueue, rateBlock) == noErr {
            deviceSampleRateListener = rateBlock
        }
    }

    private func removeDeviceListenersLocked() {
        guard let deviceID = observedDeviceID else { return }
        observedDeviceID = nil
        if let aliveBlock = deviceAliveListener {
            deviceAliveListener = nil
            var aliveAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(deviceID, &aliveAddress, controlQueue, aliveBlock)
        }
        if let rateBlock = deviceSampleRateListener {
            deviceSampleRateListener = nil
            var rateAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(deviceID, &rateAddress, controlQueue, rateBlock)
        }
    }

    private func handleDeviceAliveChanged(deviceID: AudioDeviceID) {
        guard !isStopped, activeUnit?.deviceID == deviceID else { return }
        guard !AudioCaptureManager.isDeviceAlive(deviceID) else { return }
        Self.logger.notice("Active microphone device disconnected; deviceID=\(deviceID)")
        removeDeviceListenersLocked()
        teardownUnitLocked()
        onFailure(AudioCaptureError.microphoneDeviceUnavailable)
    }

    private func handleDeviceSampleRateChanged(deviceID: AudioDeviceID) {
        guard !isStopped, activeUnit?.deviceID == deviceID else { return }
        guard AudioCaptureManager.isDeviceAlive(deviceID) else {
            handleDeviceAliveChanged(deviceID: deviceID)
            return
        }
        Self.logger.notice("Active microphone sample rate changed; rebuilding AUHAL deviceID=\(deviceID)")
        teardownUnitLocked()
        do {
            _ = try createAndStartUnitLocked(deviceID: deviceID)
        } catch {
            Self.logger.error("Failed to rebuild AUHAL after sample rate change \(AppLogger.fields(error))")
            removeDeviceListenersLocked()
            teardownUnitLocked()
            onFailure(error)
        }
    }

    private func checkStatus(_ status: OSStatus) throws {
        guard status == noErr else {
            throw AudioCaptureError.microphoneDeviceUnavailable
        }
    }

    private static let inputRenderCallback: AURenderCallback = { inRefCon, ioActionFlags, inTimeStamp, inBusNumber, inNumberFrames, _ in
        let context = Unmanaged<MicrophoneRenderContext>.fromOpaque(inRefCon).takeUnretainedValue()
        return context.render(
            actionFlags: ioActionFlags,
            timeStamp: inTimeStamp,
            busNumber: inBusNumber,
            frameCount: inNumberFrames
        )
    }
}

private final class MicrophoneRenderContext: @unchecked Sendable {
    private let audioUnit: AudioUnit
    private let clientFormat: AVAudioFormat
    private let audioQueue: DispatchQueue
    private let maxConsecutiveErrors: Int
    private let onBuffer: @Sendable (HostTimedAudioBuffer) -> Void
    private let onRenderFailure: @Sendable (OSStatus) -> Void
    private let admission = SystemAudioSampleAdmission()
    private let errorState = OSAllocatedUnfairLock(initialState: (consecutive: 0, reported: false))

    init(
        audioUnit: AudioUnit,
        clientFormat: AVAudioFormat,
        audioQueue: DispatchQueue,
        maxConsecutiveErrors: Int,
        onBuffer: @escaping @Sendable (HostTimedAudioBuffer) -> Void,
        onRenderFailure: @escaping @Sendable (OSStatus) -> Void
    ) {
        self.audioUnit = audioUnit
        self.clientFormat = clientFormat
        self.audioQueue = audioQueue
        self.maxConsecutiveErrors = maxConsecutiveErrors
        self.onBuffer = onBuffer
        self.onRenderFailure = onRenderFailure
    }

    func deactivate() {
        admission.deactivate()
    }

    func render(
        actionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        timeStamp: UnsafePointer<AudioTimeStamp>,
        busNumber: UInt32,
        frameCount: UInt32
    ) -> OSStatus {
        guard frameCount > 0 else { return noErr }
        var renderStatus: OSStatus = noErr
        admission.performIfAccepting {
            guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: clientFormat, frameCapacity: frameCount) else {
                renderStatus = kAudio_MemFullError
                return
            }
            pcmBuffer.frameLength = frameCount
            let status = AudioUnitRender(
                audioUnit,
                actionFlags,
                timeStamp,
                busNumber,
                frameCount,
                pcmBuffer.mutableAudioBufferList
            )
            renderStatus = status
            guard status == noErr else {
                let shouldFail = errorState.withLock { state -> Bool in
                    state.consecutive += 1
                    guard state.consecutive >= maxConsecutiveErrors, !state.reported else {
                        return false
                    }
                    state.reported = true
                    return true
                }
                if shouldFail {
                    audioQueue.async { [onRenderFailure] in
                        onRenderFailure(status)
                    }
                }
                return
            }

            errorState.withLock { $0.consecutive = 0 }
            let receivedHostTime = CMClockGetTime(CMClockGetHostTimeClock())
            let presentationTimeStamp = CoreAudioTimeStamp.presentationTime(
                from: timeStamp.pointee,
                fallbackHostTime: receivedHostTime
            )
            let timedBuffer = HostTimedAudioBuffer(
                buffer: pcmBuffer,
                presentationTimeStamp: presentationTimeStamp,
                receivedHostTime: receivedHostTime
            )
            audioQueue.async { [onBuffer] in
                onBuffer(timedBuffer)
            }
        }
        return renderStatus
    }
}
