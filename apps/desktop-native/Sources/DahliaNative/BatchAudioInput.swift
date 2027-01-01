@preconcurrency import AVFoundation
import Speech

extension RecordingClip {
    static func continuousRuns(_ clips: [RecordingClip]) throws -> [[RecordingClip]] {
        var runs: [[RecordingClip]] = []
        for track in Dictionary(grouping: clips, by: \.source).values {
            var previousFormat: AVAudioFormat?
            var previousEcho = false
            var end = 0.0
            for clip in track {
                let file = try AVAudioFile(forReading: clip.url)
                let format = file.processingFormat
                guard file.length > 0, format.sampleRate > 0 else { throw NativeError("録音区間を読み取れません。") }
                let echo = clip.usesEchoCancellation
                if format == previousFormat, echo == previousEcho,
                   abs(clip.start - end) <= 1 / format.sampleRate {
                    runs[runs.count - 1].append(clip)
                } else {
                    runs.append([clip])
                }
                previousFormat = format
                previousEcho = echo
                end = clip.start + Double(file.length) / format.sampleRate
            }
        }
        return runs.sorted { $0[0].start < $1[0].start }
    }
}

actor BatchAudioInput {
    private var clips: ArraySlice<RecordingClip>
    private let reference: [RecordingClip]
    private let format: AVAudioFormat
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private(set) var finished = false
    private var pending: AVAudioPCMBuffer?
    private var cursor = 0
    private var position = 0

    init(clips: [RecordingClip], reference: [RecordingClip], format: AVAudioFormat) {
        self.clips = clips[...]
        self.reference = reference
        self.format = format
    }

    func next() throws -> AnalyzerInput? {
        try Task.checkCancellation()
        if file == nil {
            guard let clip = clips.popFirst() else {
                finished = true
                return nil
            }
            if !reference.isEmpty, let filtered = try? EchoCancellation.filtered(clip, in: reference),
               let converted = try? convert(filtered) {
                return converted
            }
            file = try AVAudioFile(forReading: clip.url)
        }
        guard let file, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else {
            throw NativeError("音声の読み取りを準備できません。")
        }
        try file.read(into: buffer)
        guard buffer.frameLength > 0 else { throw NativeError("録音区間の読み取りが中断されました。") }
        if file.framePosition == file.length { self.file = nil }
        return try convert(buffer)
    }

    func nextWindow() throws -> SpeechWindow? {
        let rate = format.sampleRate
        let frames = Int(rate * SpeechWindow.seconds)
        while !finished {
            let end = position + frames
            var window = SpeechWindow(sampleRate: rate)
            while position < end {
                try Task.checkCancellation()
                if pending == nil {
                    pending = try next()?.buffer
                    cursor = 0
                }
                guard let buffer = pending else { break }
                let length = min(Int(buffer.frameLength) - cursor, end - position, Int(rate))
                let packet = try slice(buffer, frames: cursor..<(cursor + length))
                let silent = AudioLevelCalculator.rootMeanSquares(in: packet).max() == 0
                window.append(AnalyzerInput(buffer: packet), at: position, silent: silent)
                cursor += length
                position += length
                if cursor == buffer.frameLength { pending = nil }
            }
            if !window.isEmpty { return window }
        }
        return nil
    }

    // Echo cancellation can return a whole clip. Retain only the current window for replay.
    private func slice(_ buffer: AVAudioPCMBuffer, frames: Range<Int>) throws -> AVAudioPCMBuffer {
        if frames.count == buffer.frameLength { return buffer }
        let count = frames.count
        guard count > 0, let packet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw NativeError("音声区間を読み取れません。")
        }
        packet.frameLength = packet.frameCapacity
        let stride = Int(format.streamDescription.pointee.mBytesPerFrame)
        let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        let target = UnsafeMutableAudioBufferListPointer(packet.mutableAudioBufferList)
        guard source.count == target.count else { throw NativeError("音声チャンネル数が変わりました。") }
        for (src, dst) in zip(source, target) {
            guard let from = src.mData, let to = dst.mData, stride > 0,
                  frames.upperBound * stride <= Int(src.mDataByteSize), count * stride == Int(dst.mDataByteSize) else {
                throw NativeError("音声区間を読み取れません。")
            }
            to.copyMemory(from: from.advanced(by: frames.lowerBound * stride), byteCount: count * stride)
        }
        return packet
    }

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AnalyzerInput {
        if converter?.inputFormat != buffer.format {
            converter = AudioConverter.makeConverter(from: buffer.format, to: format)
        }
        guard let converter, let output = AudioConverter.convert(buffer, to: format, using: converter) else {
            throw NativeError("文字起こし用に音声を変換できません。")
        }
        return AnalyzerInput(buffer: output)
    }
}
