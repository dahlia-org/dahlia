import AVFoundation
import CoreAudio
import Speech

struct AudioError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func fail(_ error: Error) -> Never {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}

struct Line: Encodable {
    let startMs: Int
    let endMs: Int
    let source: String
    let text: String
}

struct Clip {
    let url: URL
    let source: String
    let start: Double
}

func transcribe() async throws -> [Line] {
    let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: "."), includingPropertiesForKeys: nil)
    let clips = try files.compactMap { url -> Clip? in
        guard url.lastPathComponent.wholeMatch(of: /(?:mic|system)(?:-[0-9]+)?\.caf/) != nil else { return nil }
        let sidecar = url.deletingPathExtension().appendingPathExtension("start")
        let start = try String(contentsOf: sidecar, encoding: .utf8)
        guard let seconds = Double(start), seconds.isFinite else { throw AudioError("録音開始時刻を読み取れません。") }
        return Clip(url: url, source: url.lastPathComponent.hasPrefix("mic") ? "mic" : "system", start: seconds)
    }.sorted { $0.start < $1.start }
    guard let first = clips.first else { throw AudioError("録音ファイルがありません。") }
    var lines: [Line] = []
    for clip in clips {
        let file = try AVAudioFile(forReading: clip.url)
        let offset = clip.start - first.start
        let module = SpeechTranscriber(locale: Locale(identifier: "ja-JP"), preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        try await analyzer.start(inputAudioFile: file, finishAfterFile: true)
        for try await result in module.results where result.isFinal {
            let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                let start = (offset + result.range.start.seconds) * 1000
                let end = (offset + result.range.end.seconds) * 1000
                guard let startMs = Int(exactly: start.rounded()), let endMs = Int(exactly: end.rounded()) else {
                    throw AudioError("発話時刻を取得できません。")
                }
                lines.append(Line(startMs: startMs, endMs: endMs, source: clip.source, text: text))
            }
        }
    }
    guard !lines.isEmpty else { throw AudioError("認識できる発話がありませんでした。") }
    return lines.sorted { $0.startMs < $1.startMs }
}

@main
enum MeetingAudio {
    static func main() async {
        do {
            switch CommandLine.arguments.last {
            case "record": try await record()
            case "transcribe": try await FileHandle.standardOutput.write(JSONEncoder().encode(transcribe()))
            default: throw AudioError("Expected record or transcribe")
            }
        } catch { fail(error) }
    }
}
