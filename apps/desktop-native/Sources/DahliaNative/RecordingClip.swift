import Foundation

struct RecordingClip {
    let url: URL
    let source: String
    let start: Double

    var usesEchoCancellation: Bool {
        guard source == "mic" else { return false }
        let marker = url.deletingPathExtension().appendingPathExtension("echo")
        let legacy = url.deletingLastPathComponent().appendingPathComponent("echo.enabled")
        return FileManager.default.fileExists(atPath: marker.path) || FileManager.default.fileExists(atPath: legacy.path)
    }
}

func recordingClips() throws -> [RecordingClip] {
    let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: "."), includingPropertiesForKeys: nil)
    let clips = try files.compactMap { url -> RecordingClip? in
        guard url.lastPathComponent.wholeMatch(of: /(?:mic|system)(?:-[0-9]+)?\.caf/) != nil else { return nil }
        let sidecar = url.deletingPathExtension().appendingPathExtension("start")
        let start = try String(contentsOf: sidecar, encoding: .utf8)
        guard let seconds = Double(start), seconds.isFinite else { throw NativeError("録音開始時刻を読み取れません。") }
        return RecordingClip(url: url, source: url.lastPathComponent.hasPrefix("mic") ? "mic" : "system", start: seconds)
    }.sorted { $0.start < $1.start }
    guard !clips.isEmpty else { throw NativeError("録音ファイルがありません。") }
    return clips
}
