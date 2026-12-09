@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import DahliaFoundation
import Foundation
import os

/// Captures system output audio through a macOS CoreAudio Process Tap (`AudioHardwareCreateProcessTap`)
/// attached to a private tap-only aggregate device, without using ScreenCaptureKit.
///
/// Mutable lifecycle state is confined to `controlQueue`; the IOProc callback copies incoming PCM
/// on CoreAudio's callback thread/queue and hands off to `onBuffer` without touching ScreenCaptureKit
/// or hopping to MainActor.
package final class CoreAudioSystemAudioTap: @unchecked Sendable {
    package typealias BufferHandler = @Sendable (HostTimedAudioBuffer) -> Void
    package typealias FailureHandler = @Sendable (Error) -> Void

    private static let logger = AppLogger(category: "CoreAudioSystemAudioTap")

    private struct ActiveResources {
        let tapID: AudioObjectID
        let aggregateDeviceID: AudioObjectID
        let ioProcID: AudioDeviceIOProcID
        let formatListener: AudioObjectPropertyListenerBlock
    }

    private let name: String
    private let callbackQueue: DispatchQueue
    private let controlQueue = DispatchQueue(label: "com.dahlia.systemaudio.tap-control", qos: .userInitiated)
    private let onBuffer: BufferHandler
    private let onFailure: FailureHandler
    private let admission = SystemAudioSampleAdmission()

    private var activeResources: ActiveResources?
    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var isStopped = false

    package init(
        name: String,
        callbackQueue: DispatchQueue,
        onBuffer: @escaping BufferHandler,
        onFailure: @escaping FailureHandler
    ) {
        self.name = name
        self.callbackQueue = callbackQueue
        self.onBuffer = onBuffer
        self.onFailure = onFailure
    }

    package func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            controlQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard !self.isStopped else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                do {
                    try self.startTapLocked()
                    self.installDefaultOutputListenerLocked()
                    continuation.resume()
                } catch {
                    self.teardownResourcesLocked()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    package func stop() async {
        admission.deactivate()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            controlQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.isStopped = true
                self.removeDefaultOutputListenerLocked()
                self.teardownResourcesLocked()
                continuation.resume()
            }
        }
    }

    package static func aggregateDeviceDescription(
        name: String,
        aggregateUID: String,
        tapUID: String
    ) -> [String: Any] {
        [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true,
                ],
            ],
        ]
    }

    /// Runtime failures share the sample lane so AEC fallback cannot race a microphone callback,
    /// and capture stop drains the failure notification before returning.
    package func reportFailure(_ error: Error) {
        callbackQueue.async { [onFailure] in
            onFailure(error)
        }
    }

    private func startTapLocked() throws {
        let excludedProcesses: [AudioObjectID] = AudioCaptureManager.currentProcessAudioObjectID().map { [$0] } ?? []
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
        tapDescription.name = name
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        var tapID = AudioObjectID(kAudioObjectUnknown)
        let createTapStatus = AudioHardwareCreateProcessTap(tapDescription, &tapID)
        guard createTapStatus == noErr, tapID != kAudioObjectUnknown else {
            throw Self.mappedTapError(createTapStatus)
        }

        do {
            let tapUID = try Self.tapUID(for: tapID) ?? tapDescription.uuid.uuidString
            let tapFormat = try Self.tapFormat(for: tapID)

            let aggregateUID = "com.dahlia.system-audio-tap.\(UUID().uuidString)"
            let aggregateDescription = Self.aggregateDeviceDescription(
                name: name,
                aggregateUID: aggregateUID,
                tapUID: tapUID
            )

            var aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
            let createAggregateStatus = AudioHardwareCreateAggregateDevice(
                aggregateDescription as CFDictionary,
                &aggregateDeviceID
            )
            guard createAggregateStatus == noErr, aggregateDeviceID != kAudioObjectUnknown else {
                throw SystemAudioCaptureError.aggregateDeviceCreationFailed(createAggregateStatus)
            }

            do {
                let sampleAdapter = CoreAudioTapSampleAdapter(format: tapFormat, onBuffer: onBuffer)
                let formatListener = try installFormatListener(for: tapID, sampleAdapter: sampleAdapter)
                do {
                    var ioProcID: AudioDeviceIOProcID?
                    let ioProcStatus = AudioDeviceCreateIOProcIDWithBlock(
                        &ioProcID,
                        aggregateDeviceID,
                        callbackQueue
                    ) { [admission] inNow, inInputData, inInputTime, _, _ in
                        admission.performIfAccepting {
                            let receivedHostTime = CMClockGetTime(CMClockGetHostTimeClock())
                            let presentationTime = CoreAudioTimeStamp.presentationTime(
                                from: inInputTime.pointee,
                                fallbackHostTime: CoreAudioTimeStamp.presentationTime(
                                    from: inNow.pointee,
                                    fallbackHostTime: receivedHostTime
                                )
                            )
                            sampleAdapter.receive(
                                from: inInputData,
                                presentationTimeStamp: presentationTime,
                                receivedHostTime: receivedHostTime
                            )
                        }
                    }
                    guard ioProcStatus == noErr, let ioProcID else {
                        throw SystemAudioCaptureError.ioStartFailed(ioProcStatus)
                    }

                    let startStatus = AudioDeviceStart(aggregateDeviceID, ioProcID)
                    guard startStatus == noErr else {
                        _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
                        throw Self.mappedStartError(startStatus)
                    }

                    activeResources = ActiveResources(
                        tapID: tapID,
                        aggregateDeviceID: aggregateDeviceID,
                        ioProcID: ioProcID,
                        formatListener: formatListener
                    )
                } catch {
                    var formatAddress = Self.formatAddress
                    _ = AudioObjectRemovePropertyListenerBlock(tapID, &formatAddress, controlQueue, formatListener)
                    throw error
                }
            } catch {
                _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
                throw error
            }
        } catch {
            _ = AudioHardwareDestroyProcessTap(tapID)
            throw error
        }
    }

    private func installFormatListener(
        for tapID: AudioObjectID,
        sampleAdapter: CoreAudioTapSampleAdapter
    ) throws -> AudioObjectPropertyListenerBlock {
        var formatAddress = Self.formatAddress
        let formatListener: AudioObjectPropertyListenerBlock = { [weak self, tapID] _, _ in
            guard let self, self.activeResources?.tapID == tapID else { return }
            do {
                let format = try Self.tapFormat(for: tapID)
                self.callbackQueue.async {
                    sampleAdapter.updateFormat(format)
                }
            } catch {
                self.reportFailure(error)
            }
        }
        let listenerStatus = AudioObjectAddPropertyListenerBlock(
            tapID, &formatAddress, controlQueue, formatListener
        )
        guard listenerStatus == noErr else {
            throw SystemAudioCaptureError.ioStartFailed(listenerStatus)
        }
        return formatListener
    }

    private func teardownResourcesLocked() {
        guard let resources = activeResources else { return }
        activeResources = nil
        var formatAddress = Self.formatAddress
        _ = AudioObjectRemovePropertyListenerBlock(
            resources.tapID, &formatAddress, controlQueue, resources.formatListener
        )
        // Preserve strict CoreAudio teardown order: stop IO -> destroy IOProc -> destroy aggregate -> destroy tap.
        _ = AudioDeviceStop(resources.aggregateDeviceID, resources.ioProcID)
        _ = AudioDeviceDestroyIOProcID(resources.aggregateDeviceID, resources.ioProcID)
        _ = AudioHardwareDestroyAggregateDevice(resources.aggregateDeviceID)
        _ = AudioHardwareDestroyProcessTap(resources.tapID)
    }

    private func installDefaultOutputListenerLocked() {
        guard defaultOutputListenerBlock == nil else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDefaultOutputDeviceChanged()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            controlQueue,
            block
        )
        if status == noErr {
            defaultOutputListenerBlock = block
        } else {
            Self.logger.notice("Failed to observe default output device changes; osStatus=\(status)")
        }
    }

    private func removeDefaultOutputListenerLocked() {
        guard let block = defaultOutputListenerBlock else { return }
        defaultOutputListenerBlock = nil
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            controlQueue,
            block
        )
    }

    private func handleDefaultOutputDeviceChanged() {
        guard !isStopped, activeResources != nil else { return }
        Self.logger.notice("Default output device changed; rebuilding CoreAudio system audio tap")
        teardownResourcesLocked()
        do {
            try startTapLocked()
        } catch {
            Self.logger.error("Failed to rebuild CoreAudio system audio tap \(AppLogger.fields(error))")
            teardownResourcesLocked()
            reportFailure(error)
        }
    }

    private static func tapUID(for tapID: AudioObjectID) throws -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &uid)
        guard status == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }

    private static func tapFormat(for tapID: AudioObjectID) throws -> AVAudioFormat {
        var address = formatAddress
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd)
        guard status == noErr, let format = CoreAudioPCMFormat.makeFormat(from: asbd) else {
            throw AudioCaptureError.invalidHardwareFormat
        }
        return format
    }

    private static var formatAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func mappedTapError(_ status: OSStatus) -> SystemAudioCaptureError {
        if status == kAudioHardwareIllegalOperationError {
            return .systemAudioPermissionDenied
        }
        return .tapCreationFailed(status)
    }

    private static func mappedStartError(_ status: OSStatus) -> SystemAudioCaptureError {
        if status == kAudioHardwareIllegalOperationError {
            return .systemAudioPermissionDenied
        }
        return .ioStartFailed(status)
    }
}

/// Mutable PCM format is confined to the tap's serial callback queue, together with format notifications.
package final class CoreAudioTapSampleAdapter: @unchecked Sendable {
    private var format: AVAudioFormat
    private let onBuffer: CoreAudioSystemAudioTap.BufferHandler

    package init(format: AVAudioFormat, onBuffer: @escaping CoreAudioSystemAudioTap.BufferHandler) {
        self.format = format
        self.onBuffer = onBuffer
    }

    package func updateFormat(_ format: AVAudioFormat) {
        self.format = format
    }

    package func receive(
        from inputBufferList: UnsafePointer<AudioBufferList>,
        presentationTimeStamp: CMTime,
        receivedHostTime: CMTime
    ) {
        guard let buffer = CoreAudioPCMBufferCopy.makePCMBuffer(from: inputBufferList, format: format) else { return }
        onBuffer(HostTimedAudioBuffer(
            buffer: buffer,
            presentationTimeStamp: presentationTimeStamp,
            receivedHostTime: receivedHostTime
        ))
    }
}
