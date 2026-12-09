@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import Foundation

/// Host-clock-aligned PCM buffer delivered by CoreAudio capture backends (AUHAL / Process Tap).
package struct HostTimedAudioBuffer: @unchecked Sendable {
    package let buffer: AVAudioPCMBuffer
    package let presentationTimeStamp: CMTime
    package let receivedHostTime: CMTime

    package var endPresentationTimeStamp: CMTime {
        presentationTimeStamp + CMTime(
            value: CMTimeValue(buffer.frameLength),
            timescale: CMTimeScale(buffer.format.sampleRate.rounded())
        )
    }

    package init(buffer: AVAudioPCMBuffer, presentationTimeStamp: CMTime, receivedHostTime: CMTime) {
        self.buffer = buffer
        self.presentationTimeStamp = presentationTimeStamp
        self.receivedHostTime = receivedHostTime
    }
}

package enum CoreAudioTimeStamp {
    package static func presentationTime(
        from timeStamp: AudioTimeStamp,
        fallbackHostTime: CMTime
    ) -> CMTime {
        let flags = AudioTimeStampFlags(rawValue: timeStamp.mFlags.rawValue)
        guard flags.contains(.hostTimeValid), timeStamp.mHostTime > 0 else {
            return fallbackHostTime
        }
        return CMClockMakeHostTimeFromSystemUnits(timeStamp.mHostTime)
    }
}

package enum CoreAudioPCMFormat {
    package static func makeFormat(from streamDescription: AudioStreamBasicDescription) -> AVAudioFormat? {
        guard streamDescription.mSampleRate > 0, streamDescription.mChannelsPerFrame > 0 else {
            return nil
        }
        var asbd = streamDescription
        if asbd.mChannelsPerFrame <= 2 {
            return AVAudioFormat(streamDescription: &asbd)
        }
        let layoutTag = kAudioChannelLayoutTag_DiscreteInOrder | asbd.mChannelsPerFrame
        guard let layout = AVAudioChannelLayout(layoutTag: layoutTag) else {
            return nil
        }
        return AVAudioFormat(streamDescription: &asbd, channelLayout: layout)
    }

    /// Creates a Float32 non-interleaved PCM ASBD matching the hardware's sample rate and channel count
    /// so AUHAL converts only in its client scope without reconfiguring the physical device.
    package static func makeClientFloatFormat(
        matching hardwareFormat: AudioStreamBasicDescription
    ) -> AudioStreamBasicDescription {
        let bytesPerSample = UInt32(MemoryLayout<Float32>.size)
        return AudioStreamBasicDescription(
            mSampleRate: hardwareFormat.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: bytesPerSample,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerSample,
            mChannelsPerFrame: hardwareFormat.mChannelsPerFrame,
            mBitsPerChannel: bytesPerSample * 8,
            mReserved: 0
        )
    }
}

package enum CoreAudioPCMBufferCopy {
    package static func makePCMBuffer(
        from inputBufferList: UnsafePointer<AudioBufferList>,
        format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        guard bytesPerFrame > 0 else { return nil }

        let sourceBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputBufferList))
        guard let firstBuffer = sourceBuffers.first,
              firstBuffer.mDataByteSize > 0 else {
            return nil
        }

        let frameCount = firstBuffer.mDataByteSize / bytesPerFrame
        guard frameCount > 0,
              let pcmBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        pcmBuffer.frameLength = frameCount

        let destinationBuffers = UnsafeMutableAudioBufferListPointer(pcmBuffer.mutableAudioBufferList)
        guard sourceBuffers.count == destinationBuffers.count else {
            return nil
        }

        let destinationByteCapacity = Int(frameCount) * Int(bytesPerFrame)
        for index in 0 ..< sourceBuffers.count {
            let source = sourceBuffers[index]
            guard let sourceData = source.mData,
                  let destinationData = destinationBuffers[index].mData else {
                return nil
            }
            let copyByteCount = min(Int(source.mDataByteSize), destinationByteCapacity)
            guard copyByteCount > 0 else { return nil }
            memcpy(destinationData, sourceData, copyByteCount)
            destinationBuffers[index].mDataByteSize = UInt32(copyByteCount)
        }

        return pcmBuffer
    }
}
