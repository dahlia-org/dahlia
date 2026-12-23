@preconcurrency import AVFoundation

protocol AudioInputSink: Sendable {
    func receive(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat, time: Double)
}

func copyPCM(_ input: UnsafePointer<AudioBufferList>, format: AVAudioFormat) throws -> AVAudioPCMBuffer? {
    let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
    guard let first = source.first, first.mDataByteSize > 0 else { return nil }
    let stride = format.streamDescription.pointee.mBytesPerFrame
    guard stride > 0, first.mDataByteSize.isMultiple(of: stride),
          let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: first.mDataByteSize / stride)
    else { throw NativeError("録音形式を読み取れません。") }
    pcm.frameLength = pcm.frameCapacity
    let target = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
    guard source.count == target.count else { throw NativeError("録音チャンネル数が変わりました。") }
    for (src, dst) in zip(source, target) {
        guard src.mDataByteSize == dst.mDataByteSize, let from = src.mData, let destination = dst.mData else {
            throw NativeError("録音データを読み取れません。")
        }
        memcpy(destination, from, Int(src.mDataByteSize))
    }
    return pcm
}
