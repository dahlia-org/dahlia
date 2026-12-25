import Foundation
import ScreenCaptureKit

struct CaptureWindow: Encodable {
    let id: CGWindowID
    let pid: pid_t
    let name: String

    init?(_ window: SCWindow) {
        guard let owner = window.owningApplication, owner.processID != getppid(), window.windowLayer == 0,
              !owner.applicationName.isEmpty, window.frame.width >= 100, window.frame.height >= 100 else { return nil }
        id = window.windowID
        pid = owner.processID
        name = [owner.applicationName, window.title ?? ""].filter { !$0.isEmpty }.joined(separator: " — ")
    }
}

func captureWindows() async throws -> [CaptureWindow] {
    try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows.compactMap(CaptureWindow.init)
}

struct ScreenOptions: Decodable {
    struct Target: Decodable {
        let id: CGWindowID
        let pid: pid_t
    }

    let window: Target?
    let seconds: Int
    let adaptive: Bool
    let threshold: Int
    let shared: Bool
    let crop: Bool
    let encoding: ImageEncoding
}

struct ScreenSample: Encodable {
    var excluded: [pid_t]?
    var created: Int64?
    var image: Data?
    var crop: Crop?
    var cropped: Data?
}

struct ScreenSampler {
    let options: ScreenOptions
    private typealias Region = (region: CGRect, size: CGSize)
    private var previous: Region?
    private var checkpoint: (ScreenshotSettleTracker, Region?)?
    private var tracker = ScreenshotSettleTracker()

    init(_ options: ScreenOptions) { self.options = options }

    mutating func finishSample(discard: Bool) {
        if discard, let checkpoint { (tracker, previous) = checkpoint }
        checkpoint = nil
    }

    private mutating func region(in image: CGImage) async -> CGRect? {
        guard options.shared || options.crop else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let detection = await ScreenshotSharedContentRegionDetector.analyze(image)
        let last = previous
        previous = nil
        guard let detection else { return nil }
        if let candidate = detection.candidate {
            let rect = candidate.integral.intersection(CGRect(origin: .zero, size: size))
            guard rect.width >= 2, rect.height >= 2 else { return nil }
            previous = (rect, size)
            return rect
        }
        guard let last, last.size == size, !detection.wouldClipContent(last.region, imageSize: size) else { return nil }
        return last.region
    }

    mutating func sample(_ image: CGImage, at now: ContinuousClock.Instant) async throws -> ScreenSample {
        if options.window == nil { checkpoint = (tracker, previous) }
        let created = Int64(Date().timeIntervalSince1970 * 1000)
        let rect = await region(in: image)
        let selected = rect.flatMap { image.cropping(to: $0) }
        let frame = options.shared ? selected ?? image : image
        guard let fingerprint = ScreenshotChangeDetector.fingerprint(for: frame) else { throw NativeError("画像を比較できません。") }
        let ratio = Double(options.threshold) / 100
        tracker.ingest(fingerprint, at: now, changeThresholdRatio: ratio)
        guard tracker.shouldCapture(at: now, interval: .seconds(options.seconds), isAdaptive: options.adaptive,
                                    changeThresholdRatio: ratio) else { return ScreenSample() }
        let reference = tracker.captureReference(at: now, isAdaptive: options.adaptive)
        let duplicate = tracker.matchesSavedScreen(fingerprint, reference: reference, changeThresholdRatio: ratio)
        tracker.commit(reference)
        guard !duplicate else { return ScreenSample() }
        tracker.rememberSavedScreen(fingerprint)
        var result = ScreenSample(created: created, image: try options.encoding.encode(image))
        if options.crop, let rect {
            guard let selected else { throw NativeError("切り抜きに失敗しました。") }
            let size = CGSize(width: image.width, height: image.height)
            result.crop = Crop(left: rect.minX / size.width, top: rect.minY / size.height,
                               right: rect.maxX / size.width, bottom: rect.maxY / size.height)
            result.cropped = try options.encoding.encode(selected)
        }
        return result
    }
}

func watchScreen(_ input: String) async throws {
    let options = try JSONDecoder().decode(ScreenOptions.self, from: Data(input.utf8))
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    let displayID = CGMainDisplayID()
    var filter: SCContentFilter
    if let target = options.window {
        guard let window = content.windows.first(where: { $0.windowID == target.id && $0.owningApplication?.processID == target.pid }),
              CaptureWindow(window) != nil else { throw NativeError("指定したウィンドウが見つかりません。") }
        filter = SCContentFilter(desktopIndependentWindow: window)
    } else {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw NativeError("主画面が見つかりません。") }
        filter = SCContentFilter(display: display, excludingWindows: [])
    }
    let config = SCStreamConfiguration()
    let scale = CGFloat(filter.pointPixelScale)
    config.width = Int(filter.contentRect.width * scale)
    config.height = Int(filter.contentRect.height * scale)
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    var sampler = ScreenSampler(options)
    var excluded: [pid_t] = []
    while let request = readLine() {
        if options.window == nil {
            // The next display request accepts the prior sample unless Bun explicitly discarded it.
            sampler.finishSample(discard: request == "discard")
            if request == "discard" { continue }
            let processes = try JSONDecoder().decode([pid_t].self, from: Data(request.utf8))
            if processes != excluded {
                guard let updated = try await displayFilter(displayID, excluding: processes) else {
                    try FileHandle.standardOutput.write(contentsOf: Data("{}\n".utf8))
                    continue
                }
                filter = updated
                excluded = processes
            }
        }
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        var sample = try await sampler.sample(image, at: .now)
        if !excluded.isEmpty { sample.excluded = excluded }
        var line = try encoder.encode(sample)
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
    }
}

private func displayFilter(_ displayID: CGDirectDisplayID, excluding processes: [pid_t]) async throws -> SCContentFilter? {
    // A new caption helper may take a moment to register with ScreenCaptureKit.
    for attempt in 0 ..< 10 {
        if attempt > 0 { try await Task.sleep(for: .milliseconds(100)) }
        let snapshot = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let display = snapshot.displays.first(where: { $0.displayID == displayID }) else {
            throw NativeError("主画面が見つかりません。")
        }
        let apps = snapshot.applications.filter { processes.contains($0.processID) }
        if Set(apps.map(\.processID)) == Set(processes) {
            return SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        }
    }
    return nil
}
