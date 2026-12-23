import AVFoundation

func play(offset: Double) async throws {
    guard offset.isFinite, offset >= 0 else { throw NativeError("再生位置を確認してください。") }
    let clips = try recordingClips()
    let origin = clips[0].start + offset / 1000
    var players: [(player: AVAudioPlayer, end: ContinuousClock.Instant)] = []
    let clock = ContinuousClock()
    let start = clock.now.advanced(by: .milliseconds(150))
    for clip in clips {
        let delay = clip.start - origin
        guard delay.isFinite, abs(delay) < 604_800 else { throw NativeError("録音時刻を確認してください。") }
        try await clock.sleep(until: start.advanced(by: .seconds(delay - 1)))
        players.removeAll { $0.end < clock.now && !$0.player.isPlaying }
        let player = try AVAudioPlayer(contentsOf: clip.url)
        guard player.prepareToPlay() else { throw NativeError("再生を準備できません。") }
        let remaining = clock.now.duration(to: start).components
        let seconds = delay + Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
        if seconds <= -player.duration { continue }
        player.currentTime = max(0, -seconds)
        guard player.play(atTime: player.deviceCurrentTime + max(0, seconds)) else { throw NativeError("音声を再生できません。") }
        players.append((player, start.advanced(by: .seconds(delay + player.duration))))
    }
    guard !players.isEmpty else { throw NativeError("再生位置に音声がありません。") }
    while players.contains(where: { $0.end > clock.now || $0.player.isPlaying }) { try await Task.sleep(for: .milliseconds(100)) }
}
