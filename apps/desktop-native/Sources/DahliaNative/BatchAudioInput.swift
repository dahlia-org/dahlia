@preconcurrency import AVFoundation
import Speech

extension RecordingClip {
    static func continuousRuns(_ clips: [RecordingClip], locales: [URL: Locale] = [:]) throws -> [[RecordingClip]] {
        var runs: [[RecordingClip]] = []
        for track in Dictionary(grouping: clips, by: \.source).values {
            var previousFormat: AVAudioFormat?
            var previousLocale: Locale?
            var previousEcho = false
            var end = 0.0
            for clip in track {
                let file = try AVAudioFile(forReading: clip.url)
                let format = file.processingFormat
                guard file.length > 0, format.sampleRate > 0 else { throw NativeError("録音区間を読み取れません。") }
                let echo = clip.usesEchoCancellation
                if format == previousFormat, locales[clip.url] == previousLocale, echo == previousEcho,
                   abs(clip.start - end) <= 1 / format.sampleRate {
                    runs[runs.count - 1].append(clip)
                } else {
                    runs.append([clip])
                }
                previousFormat = format
                previousEcho = echo
                previousLocale = locales[clip.url]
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
