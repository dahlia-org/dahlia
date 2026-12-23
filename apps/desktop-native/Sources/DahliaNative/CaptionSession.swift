@preconcurrency import AVFoundation
import Synchronization

struct CaptionChange: Decodable, Sendable {
    let revision: String
    let subtitleLocale: String
    let subtitleSource: RecordingSource?

    func available() async -> Bool {
        guard UUID(uuidString: revision) != nil else { return false }
        guard subtitleSource != nil else { return subtitleLocale.isEmpty }
        guard !subtitleLocale.isEmpty, subtitleLocale.utf8.count <= 64 else { return false }
        return await CaptionRecognizer.installed(for: Locale(identifier: subtitleLocale)) != nil
    }

    func report(applied: Bool) {
        RecordingOutput.send(["revision": revision, "status": applied ? "captionsChanged" : "captionsRejected"])
    }
}

actor CaptionSession {
    private let settings: RecordingOptions
    private let journal: SpeechJournal?
    private var selection: CaptionChange
    private var tracks: [RecordingSource: TrackCaptions] = [:]

    init(settings: RecordingOptions, journal: SpeechJournal?) {
        self.settings = settings
        self.journal = journal
        selection = CaptionChange(revision: "", subtitleLocale: settings.subtitleLocale, subtitleSource: settings.subtitleSource)
    }

    func attach(_ range: CaptureInputs.Range) -> TrackCaptions {
        let track = TrackCaptions(range: range, settings: settings, journal: journal)
        tracks[range.source] = track
        track.select(selection)
        return track
    }

    func detach(_ source: RecordingSource) {
        tracks[source] = nil
    }

    func change(_ request: CaptionChange) async {
        let available = await request.available()
        guard !Task.isCancelled else { return }
        request.report(applied: available)
        guard available else { return }
        selection = request
        for track in tracks.values { track.select(request) }
    }
}

final class TrackCaptions: Sendable {
    private let source: RecordingSource
    private let stop: CaptureStop
    private let settings: RecordingOptions
    let draft: LiveCaptions?
    private let display = Mutex<LiveCaptions?>(nil)

    init(range: CaptureInputs.Range, settings: RecordingOptions, journal: SpeechJournal?) {
        source = range.source
        stop = range.stop
        self.settings = settings
        if let locale = settings.draftLocale, let journal {
            draft = LiveCaptions(source: range.source.rawValue, locale: Locale(identifier: locale), journal: journal,
                                 segments: settings.subtitleSegments, target: settings.translateTo, stop: range.stop)
        } else {
            draft = nil
        }
    }

    func select(_ selection: CaptionChange) {
        let enabled = selection.subtitleSource == source || selection.subtitleSource == .both
        let shared = draft != nil && selection.subtitleLocale == settings.draftLocale
        draft?.display(enabled && shared ? selection.revision : nil)
        var replacement: LiveCaptions?
        if enabled && !shared {
            replacement = LiveCaptions(source: source.rawValue, locale: Locale(identifier: selection.subtitleLocale), journal: nil,
                                       segments: settings.subtitleSegments, target: settings.translateTo, stop: stop)
            replacement?.display(selection.revision)
        }
        let previous = display.withLock { current in
            let old = current
            current = replacement
            return old
        }
        previous?.display(nil)
    }

    func submit(_ buffer: AVAudioPCMBuffer) {
        draft?.submit(buffer)
        display.withLock { $0 }?.submit(buffer)
    }
}
