@preconcurrency import AVFoundation
import DahliaAEC3

enum EchoCancellation {
    private static let rate = 16_000.0
    private static let failure = NativeError("エコー抑制を利用できません。")

    static func filtered(_ microphone: RecordingClip, in clips: [RecordingClip]) throws -> AVAudioPCMBuffer? {
        guard microphone.source == "mic",
              let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        let capture = try convert(AVAudioFile(forReading: microphone.url), to: format)
        let count = Int(capture.frameLength)
        guard count > 0, let input = capture.floatChannelData?[0] else { return nil }
        var reference = [Float](repeating: 0, count: count)
        var overlaps = false
        for clip in clips where clip.source == "system" {
            let delta = clip.start - microphone.start
            guard delta < Double(count) / rate, delta > -310 else { continue }
            let file = try AVAudioFile(forReading: clip.url)
            guard delta + Double(file.length) / file.processingFormat.sampleRate > 0 else { continue }
            let buffer = try convert(file, to: format)
            let offset = Int((delta * rate).rounded())
            let start = max(offset, 0)
            let length = min(count - start, Int(buffer.frameLength) + min(offset, 0))
            guard length > 0, let samples = buffer.floatChannelData?[0] else { continue }
            reference.withUnsafeMutableBufferPointer { target in
                target.baseAddress?.advanced(by: start).update(from: samples.advanced(by: start - offset), count: length)
            }
            overlaps = true
        }
        guard overlaps, let processor = dahlia_aec3_create(Int32(rate)) else { return nil }
        defer { dahlia_aec3_destroy(processor) }
        let size = dahlia_aec3_frame_size(processor)
        guard size > 0 else { throw failure }
        var output = [Float](repeating: 0, count: size)
        try reference.withUnsafeBufferPointer { samples in
            guard let render = samples.baseAddress else { throw failure }
            for index in stride(from: 0, through: count - size, by: size) {
                guard dahlia_aec3_process_render(processor, render + index, size) == 0,
                      dahlia_aec3_process_capture(processor, input + index, &output, size) == 0 else { throw failure }
                (input + index).update(from: output, count: size)
            }
        }
        return capture
    }

    static func convert(_ file: AVAudioFile, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration > 0, duration <= 310,
              let converter = AudioConverter.makeConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(ceil(duration * format.sampleRate))),
              let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { throw failure }
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { requested, state in
            guard file.framePosition < file.length else { state.pointee = .endOfStream; return nil }
            do { try file.read(into: chunk, frameCount: min(requested, chunk.frameCapacity)) }
            catch { state.pointee = .noDataNow; return nil }
            guard chunk.frameLength > 0 else { state.pointee = .endOfStream; return nil }
            state.pointee = .haveData
            return chunk
        }
        guard status != .error, output.frameLength + 1 >= output.frameCapacity else {
            if let error { throw error }
            throw NativeError("エコー抑制の音声変換が不完全です (\(output.frameLength)/\(output.frameCapacity))。")
        }
        return output
    }
}
