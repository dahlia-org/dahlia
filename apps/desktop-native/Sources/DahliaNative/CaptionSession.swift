@preconcurrency import AVFoundation
import Synchronization

struct CaptionChange: Decodable, Sendable {
    let revision: String
    let subtitleLocale: String
    let subtitleSource: RecordingSource?

    func resolved(detection: CaptionDetection? = nil) async -> [Locale]? {
        guard UUID(uuidString: revision) != nil else { return nil }
        guard subtitleSource != nil else { return subtitleLocale.isEmpty ? [] : nil }
        guard !subtitleLocale.isEmpty, subtitleLocale.utf8.count <= 64 else { return nil }
        if subtitleLocale == "auto" {
            return try? await detection?.locales()
        }
        return await CaptionRecognizer.installed(for: Locale(identifier: subtitleLocale)) != nil ? [] : nil
    }

    func report(applied: Bool) {
        RecordingOutput.send(["revision": revision, "status": applied ? "captionsChanged" : "captionsRejected"])
    }
}

actor CaptionSession {
    private let settings: RecordingOptions
    private let journal: SpeechJournal?
    private var requested: CaptionChange
    private var inputs: RecordingSource
    private var automaticCandidates: [Locale] = []
    private var selection: CaptionChange {
        guard inputs != .both, let preferred = requested.subtitleSource, preferred != inputs else { return requested }
        return CaptionChange(revision: requested.revision, subtitleLocale: requested.subtitleLocale, subtitleSource: .both)
    }
    private var languages: [RecordingSource: CaptionLanguage] = [:]
    private var tracks: [RecordingSource: TrackCaptions] = [:]

    init(settings: RecordingOptions, journal: SpeechJournal?) {
        self.settings = settings
        self.journal = journal
        inputs = settings.source
        requested = CaptionChange(revision: "", subtitleLocale: settings.subtitleLocale, subtitleSource: settings.subtitleSource)
    }

    func attach(_ range: CaptureInputs.Range) -> TrackCaptions {
        let source = range.source
        let language = languages[source]?.successor() ?? CaptionLanguage()
        let resume = journal != nil && selection.subtitleLocale == "auto" && settings.subtitleLocale != "auto" &&
            (selection.subtitleSource == .both || selection.subtitleSource == source)
        let track = TrackCaptions(range: range, settings: settings, journal: journal, language: language,
                                  resumeAutomatic: resume ? selection.revision : nil) { [weak self] in
            Task { await self?.reconcileDraft(source) }
        }
        languages[source] = track.language
        tracks[source] = track
        if !resume { track.select(selection) }
        return track
    }

    private func reconcileDraft(_ source: RecordingSource) {
        tracks[source]?.reconcile(selection)
    }

    func detach(_ source: RecordingSource) {
        tracks.removeValue(forKey: source)?.detach()
    }

    // Only an acknowledged input switch changes the route. Detach also runs on interruptions.
    func inputChanged(_ source: RecordingSource, enabled: Bool, report: @Sendable () -> Void) {
        let other: RecordingSource = source == .mic ? .system : .mic
        let previous = selection.subtitleSource
        if !enabled { inputs = other }
        else if inputs != source { inputs = .both }
        guard previous != selection.subtitleSource, let track = tracks[other] else { return report() }
        track.delivery.changing(true)
        track.select(selection, automaticCandidates: automaticCandidates)
        report()
        track.delivery.changing(false)
    }

    func change(_ request: CaptionChange) async {
        let resolved = await request.resolved(detection: settings.captionDetection)
        guard !Task.isCancelled else { return }
        guard let resolved else { request.report(applied: false); return }
        requested = request
        automaticCandidates = resolved
        for track in tracks.values {
            track.delivery.changing(true)
            track.select(selection, automaticCandidates: resolved)
        }
        request.report(applied: true)
        for track in tracks.values { track.delivery.changing(false) }
    }
}

final class TrackCaptions: Sendable {
    private let source: RecordingSource
    private let stop: CaptureStop
    private let settings: RecordingOptions
    let draft: LiveCaptions?
    let delivery: CaptionDelivery
    let language: CaptionLanguage
    private struct Display {
        var separate: LiveCaptions?
        var pending: LiveCaptions.PendingDisplay?
    }

    private let display = Mutex(Display())
    private let generation = Atomic<UInt64>(0)
    var captureGeneration: UInt64 { generation.load(ordering: .acquiring) }
    var separateDisplay: LiveCaptions? { display.withLock { $0.separate } }

    init(range: CaptureInputs.Range, settings: RecordingOptions, journal: SpeechJournal?, language draftLanguage: CaptionLanguage = CaptionLanguage(),
         resumeAutomatic: String? = nil, onStateChange: @escaping @Sendable () -> Void = {}) {
        let automaticDraft = journal != nil && settings.subtitleLocale == "auto"
        language = automaticDraft ? draftLanguage.successor() : draftLanguage
        source = range.source
        stop = range.stop
        delivery = range.captions
        self.settings = settings
        if let journal {
            draft = LiveCaptions(source: range.source.rawValue, locale: Locale(identifier: settings.subtitleLocale), journal: journal,
                                 segments: settings.subtitleSegments, target: settings.translateTo, stop: range.stop, delivery: delivery, language: draftLanguage,
                                 detection: automaticDraft ? settings.captionDetection : nil,
                                 initialRevision: resumeAutomatic, displayDetection: settings.captionDetection, onStateChange: onStateChange)
            if resumeAutomatic != nil { display.withLock { $0.pending = .init() } }
        } else {
            draft = nil
        }
    }

    func detach() {
        display.withLock { route in
            route.separate?.projection.select(nil)
            route = Display()
        }
    }

    func select(_ selection: CaptionChange, automaticCandidates: [Locale] = []) {
        display.withLock { route in
            route.separate?.projection.select(nil)
            route = Display()
            configure(&route, selection, automaticCandidates)
            generation.wrappingAdd(1, ordering: .releasing)
        }
    }

    func reconcile(_ selection: CaptionChange) {
        display.withLock { route in
            let locales = draft?.activeLocales
            guard route.separate == nil, locales?.isEmpty != true, route.pending != nil || locales == nil else { return }
            if locales != nil, draft?.projection.selection.automatic == true {
                route.pending = nil
                return
            }
            configure(&route, selection, [])
        }
    }

    private func configure(_ route: inout Display, _ selection: CaptionChange, _ automaticCandidates: [Locale]) {
        let enabled = selection.subtitleSource == source || selection.subtitleSource == .both
        let locales = draft?.activeLocales
        let fixed = enabled && settings.subtitleLocale == "auto" && selection.subtitleLocale != "auto"
        let pending = fixed && locales?.isEmpty == true
        let candidate = fixed ? locales?.first { $0.identifier(.bcp47) == selection.subtitleLocale } : nil
        let automatic = CaptionDetection.sharesFixedDraft(settings.subtitleLocale, candidates: automaticCandidates)
        let shared = locales != nil && (selection.subtitleLocale == settings.subtitleLocale || candidate != nil || pending || automatic)
        // A pending fixed caption already rides the draft. Keep PCM only for a possible locale mismatch.
        if route.pending == nil || !shared {
            let requested = pending ? Locale(identifier: selection.subtitleLocale) : candidate
            draft?.projection.select(enabled && shared ? selection.revision : nil, fixedCandidate: requested, automatic: automatic)
        }
        if enabled && !shared {
            let separate = LiveCaptions(source: source.rawValue, locale: Locale(identifier: selection.subtitleLocale), journal: nil,
                                        segments: settings.subtitleSegments, target: settings.translateTo, stop: stop, delivery: delivery, language: language,
                                        detection: selection.subtitleLocale == "auto" ? settings.captionDetection : nil,
                                        initialRevision: selection.revision)
            route.pending?.transfer(to: separate)
            route.separate = separate
        }
        if !pending { route.pending = nil }
        else if route.pending == nil { route.pending = .init() }
    }

    func submit(_ buffer: AVAudioPCMBuffer, captured: UInt64) {
        display.withLock { route in
            let current = captured == captureGeneration
            draft?.submit(buffer, visible: current)
            guard current else { return }
            route.pending?.append(buffer)
            route.separate?.submit(buffer)
        }
    }
}
