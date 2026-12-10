import AudioToolbox
@preconcurrency import AVFoundation
import Foundation
import os

/// Bounds PCM retained ahead of AEC/conversion; every lost callback fails the source once.
final class MicrophoneSampleDelivery: Sendable {
    static let maximumPendingBuffers = 64
    static let maximumPendingBytes = 8 * 1024 * 1024

    private struct State {
        var pendingBuffers = 0
        var pendingBytes = 0
        var failed = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let admission: SystemAudioSampleAdmission
    private let audioQueue: DispatchQueue
    private let onBuffer: @Sendable (HostTimedAudioBuffer) -> Void
    private let onFailure: @Sendable (OSStatus) -> Void

    init(
        admission: SystemAudioSampleAdmission,
        audioQueue: DispatchQueue,
        onBuffer: @escaping @Sendable (HostTimedAudioBuffer) -> Void,
        onFailure: @escaping @Sendable (OSStatus) -> Void
    ) {
        self.admission = admission
        self.audioQueue = audioQueue
        self.onBuffer = onBuffer
        self.onFailure = onFailure
    }

    func submit(_ buffer: HostTimedAudioBuffer) {
        let bytes = UnsafeMutableAudioBufferListPointer(buffer.buffer.mutableAudioBufferList)
            .reduce(0) { $0 + Int($1.mDataByteSize) }
        let accepted = state.withLock { state in
            guard !state.failed,
                  state.pendingBuffers < Self.maximumPendingBuffers,
                  bytes <= Self.maximumPendingBytes - state.pendingBytes else { return false }
            state.pendingBuffers += 1
            state.pendingBytes += bytes
            return true
        }
        guard accepted else {
            fail(kAudioUnitErr_TooManyFramesToProcess)
            return
        }
        audioQueue.async { [self] in
            onBuffer(buffer)
            state.withLock { state in
                state.pendingBuffers -= 1
                state.pendingBytes -= bytes
            }
        }
    }

    func fail(_ status: OSStatus) {
        guard status != noErr else { return }
        let shouldReport = state.withLock { state in
            guard !state.failed else { return false }
            state.failed = true
            return true
        }
        guard shouldReport else { return }
        admission.deactivate()
        audioQueue.async { [onFailure] in onFailure(status) }
    }
}
