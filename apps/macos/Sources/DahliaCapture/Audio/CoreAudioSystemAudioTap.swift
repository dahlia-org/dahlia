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
    }

    private let name: String
    private let callbackQueue: DispatchQueue
    private let controlQueue = DispatchQueue(label: "com.dahlia.systemaudio.tap-control", qos: .userInitiated)
    private let onBuffer: BufferHandler
    private let onFailure: FailureHandler
    private let admission = SystemAudioSampleAdmission()
    private let firstFailure = OSAllocatedUnfairLock<Error?>(initialState: nil)

    package var captureFailure: Error? { firstFailure.withLock(\.self) }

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
            // Waiting for playback can block other apps from starting their microphones.
            kAudioAggregateDeviceTapAutoStartKey: false,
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
        let shouldReport = firstFailure.withLock { failure in
            guard failure == nil else { return false }
            failure = error
            return true
        }
        guard shouldReport else { return }
        admission.deactivate()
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
            let expectedFormat = try Self.tapFormat(for: tapID)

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
                let capturedTapID = tapID
                let sampleAdapter = CoreAudioTapSampleAdapter(
                    expectedFormat: expectedFormat,
                    formatProvider: { try Self.tapFormat(for: capturedTapID) },
                    onBuffer: onBuffer,
                    onFailure: { [weak self] error in self?.reportFailure(error) }
                )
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
                    ioProcID: ioProcID
                )
            } catch {
                _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
                throw error
            }
        } catch {
            _ = AudioHardwareDestroyProcessTap(tapID)
            throw error
        }
    }

    private func teardownResourcesLocked() {
        guard let resources = activeResources else { return }
        activeResources = nil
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

    /// A restart gap cannot be represented by the frame-count recording sink.
    /// Fail the source instead of resuming PCM on the old recording timeline.
    func handleDefaultOutputDeviceChanged() {
        guard !isStopped else { return }
        isStopped = true
        Self.logger.notice("Default output device changed; stopping CoreAudio system audio tap")
        reportFailure(SystemAudioCaptureError.outputDeviceChanged)
        removeDefaultOutputListenerLocked()
        teardownResourcesLocked()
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

/// Untagged native buffers cannot safely span a format transition. Validate the fixed
/// format at the decode boundary and fail instead of guessing from a delayed notification.
package final class CoreAudioTapSampleAdapter: @unchecked Sendable {
    private let expectedFormat: AVAudioFormat
    private let formatProvider: @Sendable () throws -> AVAudioFormat
    private let onBuffer: CoreAudioSystemAudioTap.BufferHandler
    private let onFailure: CoreAudioSystemAudioTap.FailureHandler

    package init(
        expectedFormat: AVAudioFormat,
        formatProvider: @escaping @Sendable () throws -> AVAudioFormat,
        onBuffer: @escaping CoreAudioSystemAudioTap.BufferHandler,
        onFailure: @escaping CoreAudioSystemAudioTap.FailureHandler
    ) {
        self.expectedFormat = expectedFormat
        self.formatProvider = formatProvider
        self.onBuffer = onBuffer
        self.onFailure = onFailure
    }

    package func receive(
        from inputBufferList: UnsafePointer<AudioBufferList>,
        presentationTimeStamp: CMTime,
        receivedHostTime: CMTime
    ) {
        guard UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputBufferList))
            .contains(where: { $0.mDataByteSize > 0 }) else { return }
        let buffer: AVAudioPCMBuffer
        do {
            let format = try formatProvider()
            guard format == expectedFormat else { throw AudioCaptureError.invalidHardwareFormat }
            guard let copied = CoreAudioPCMBufferCopy.makePCMBuffer(from: inputBufferList, format: format) else {
                throw AudioCaptureError.invalidHardwareFormat
            }
            buffer = copied
        } catch {
            onFailure(error)
            return
        }
        onBuffer(HostTimedAudioBuffer(
            buffer: buffer,
            presentationTimeStamp: presentationTimeStamp,
            receivedHostTime: receivedHostTime
        ))
    }
}
