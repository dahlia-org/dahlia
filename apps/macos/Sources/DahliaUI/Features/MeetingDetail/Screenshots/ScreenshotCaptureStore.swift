import AppKit
import CoreGraphics
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation
import UniformTypeIdentifiers

private let screenshotCaptureLogger = AppLogger(category: "ScreenshotCaptureStore")

/// Owns screenshot source selection, capture control and the displayed meeting's image projection.
@MainActor
@Observable
package final class ScreenshotCaptureStore {
    package struct Context {
        package let isListening: Bool
        package let isRecordingStartPending: Bool
        package let isSummaryGenerating: Bool
        package let activeMeetingID: UUID?
        package let displayedMeetingID: UUID?
        package let activeDatabase: (any WriteDatabase)?
        package let displayedDatabase: (any WriteDatabase)?
        package let workspaceURL: URL?
        package let sessionID: UUID?

        package init(
            isListening: Bool,
            isRecordingStartPending: Bool,
            isSummaryGenerating: Bool,
            activeMeetingID: UUID? = nil,
            displayedMeetingID: UUID? = nil,
            activeDatabase: (any WriteDatabase)? = nil,
            displayedDatabase: (any WriteDatabase)? = nil,
            workspaceURL: URL? = nil,
            sessionID: UUID? = nil
        ) {
            self.isListening = isListening
            self.isRecordingStartPending = isRecordingStartPending
            self.isSummaryGenerating = isSummaryGenerating
            self.activeMeetingID = activeMeetingID
            self.displayedMeetingID = displayedMeetingID
            self.activeDatabase = activeDatabase
            self.displayedDatabase = displayedDatabase
            self.workspaceURL = workspaceURL
            self.sessionID = sessionID
        }
    }

    private let settings: AppSettings
    let screenshotImageLoader: ScreenshotImageLoader
    private let automaticScreenshotCaptureControl: AutomaticScreenshotCaptureControl
    private let readContext: @MainActor () -> Context?
    private let reportError: @MainActor (String?, UUID?) -> Void
    private let didFinishDeletion: @MainActor () -> Void

    package init(
        settings: AppSettings,
        imageLoader: ScreenshotImageLoader,
        captureControl: AutomaticScreenshotCaptureControl,
        context: @escaping @MainActor () -> Context?,
        reportError: @escaping @MainActor (String?, UUID?) -> Void,
        didFinishDeletion: @escaping @MainActor () -> Void
    ) {
        self.settings = settings
        screenshotImageLoader = imageLoader
        automaticScreenshotCaptureControl = captureControl
        readContext = context
        self.reportError = reportError
        self.didFinishDeletion = didFinishDeletion
    }

    private var isListening: Bool { readContext()?.isListening == true }
    private var isRecordingStartPending: Bool { readContext()?.isRecordingStartPending == true }
    private var isSummaryGenerating: Bool { readContext()?.isSummaryGenerating == true }
    var currentMeetingId: UUID? { readContext()?.displayedMeetingID }
    private var activeMeetingIdForSessionControls: UUID? { readContext()?.activeMeetingID }
    var currentDbQueue: (any WriteDatabase)? { readContext()?.displayedDatabase }
    private var activeDbQueueForSessionControls: (any WriteDatabase)? { readContext()?.activeDatabase }
    private var currentWorkspaceURL: URL? { readContext()?.workspaceURL }
    private func setErrorMessage(_ message: String?, meetingId: UUID?) { reportError(message, meetingId) }

    package func finishRecordingSelection() {
        meetingWindowSelectionTask?.cancel()
        if automaticallySelectedScreenshotSource != nil { screenshotCaptureSource = .none }
    }

    #if DEBUG
        package func setDeletionInProgressForTesting(_ inProgress: Bool) { isDeletingScreenshots = inProgress }
    #endif

    package var contentProvider: ScreenshotContentProvider { screenshotImageLoader.contentProvider }

    package let screenshotStore = ScreenshotStore()

    package private(set) var isDeletingScreenshots = false {
        didSet {
            guard oldValue, !isDeletingScreenshots else { return }
            didFinishDeletion()
        }
    }

    /// キャプチャ対象として選択可能なウィンドウ一覧。
    package var availableWindows: [ScreenshotWindowOption] = []
    private var availableWindowsRefreshTask: Task<Void, Never>?
    package private(set) var meetingWindowSelectionTask: Task<Void, Never>?
    /// 会議リンクから自動で選んだ取得対象。ユーザーが選び直していなければ、録音の停止時に未設定へ戻す。
    private var automaticallySelectedScreenshotSource: ScreenshotCaptureSource?
    /// スクリーンショット取得対象。未設定の場合はキャプチャしない。
    package private(set) var screenshotCaptureSource: ScreenshotCaptureSource = .none {
        didSet {
            guard screenshotCaptureSource != oldValue else { return }
            // ユーザーが選び直した対象は、録音の停止時に未設定へ戻さない。
            if screenshotCaptureSource != automaticallySelectedScreenshotSource {
                automaticallySelectedScreenshotSource = nil
            }
            syncAutomaticScreenshotCaptureState()
        }
    }

    // MARK: - Screenshot

    package func selectScreenshotSource(_ source: ScreenshotCaptureSource) {
        meetingWindowSelectionTask?.cancel()
        automaticallySelectedScreenshotSource = nil
        screenshotCaptureSource = source
    }

    /// キャプチャ対象のウィンドウ一覧を更新する。
    /// ScreenCaptureKit を呼ばず、画面収録が許可されている場合のみ CGWindowList から列挙する。
    package func refreshAvailableWindows() {
        guard availableWindowsRefreshTask == nil else { return }
        guard CGPreflightScreenCaptureAccess() else {
            if !availableWindows.isEmpty {
                availableWindows = []
            }
            return
        }
        let myBundleID = Bundle.main.bundleIdentifier
        availableWindowsRefreshTask = Task {
            defer { availableWindowsRefreshTask = nil }
            let snapshots = await Self.allWindowSnapshots()
            let newWindows = ScreenshotWindowOption.build(
                from: snapshots,
                excludingBundleID: myBundleID
            )
            if newWindows != self.availableWindows {
                self.availableWindows = newWindows
            }
            // 選択中のウィンドウが一覧から消えていたら未設定に戻す。
            if case let .window(id) = screenshotCaptureSource,
               !self.availableWindows.contains(where: { $0.id == id }) {
                screenshotCaptureSource = .none
            }
        }
    }

    /// 会議ウィンドウの自動選択が有効なら、会議リンクを開く直前のウィンドウを控える。無効なら nil。
    package func windowTitlesBeforeOpeningMeetingLink(
        snapshot: @escaping @Sendable () -> [CGWindowID: String] = { ScreenshotWindowOption.Snapshot.titlesOnScreen() }
    ) -> Task<[CGWindowID: String], Never>? {
        guard settings.automaticScreenshotSelectsMeetingWindow else { return nil }
        return Task { await Self.windowTitles(snapshot) }
    }

    /// 会議リンクを開いたアプリのウィンドウのうち、開いた後に現れたかタイトルが変わったものを、未設定のスクリーンショット取得対象に選ぶ。
    /// リンクを開く操作で録音の開始が受け付けられた直後に呼ぶ。選んだ対象はその録音だけのもので、停止時に未設定へ戻す。
    package func selectScreenshotWindow(
        openedBy opening: Task<String?, Never>,
        titlesBeforeOpening: Task<[CGWindowID: String], Never>
    ) {
        meetingWindowSelectionTask?.cancel()
        meetingWindowSelectionTask = Task {
            let titlesBeforeOpening = await titlesBeforeOpening.value
            guard let bundleIdentifier = await opening.value, !bundleIdentifier.isEmpty else { return }
            // 会議のウィンドウは遅れて開くことが多いので、間隔を広げながら待つ（合計 31 秒）。
            // 参加前の案内画面のように途中で閉じるウィンドウを選ぶこともあるため、選んだ後も最後まで見直す。
            let waits: [Duration] = [1, 2, 4, 8, 16].map { .seconds($0) }
            var selectedWindowID: CGWindowID?
            for (index, wait) in waits.enumerated() {
                try? await Task.sleep(for: wait)
                // 開始待ちでも録音中でもなければ、この選択の持ち主の録音は始まらなかったか終わっている。
                guard canSelectMeetingWindow(replacing: selectedWindowID),
                      isRecordingStartPending || isListening else { return }
                guard isListening else { continue }
                let (windows, selectedWindowExists) = await Self.windowsOnScreen(checking: selectedWindowID)
                // ウィンドウの取得を待つ間に、停止や手動の選択が入っていないか確かめ直す。
                guard canSelectMeetingWindow(replacing: selectedWindowID), isListening else { return }
                if selectedWindowExists {
                    continue
                }
                // 最後まで見つからなければ、タイトルが変わらないタブ表示などとみなして最前面のウィンドウを選ぶ。
                selectedWindowID = ScreenshotWindowOption.meetingWindowID(
                    from: windows,
                    bundleIdentifier: bundleIdentifier,
                    titlesBeforeOpening: titlesBeforeOpening
                ) ?? (index == waits.indices.last
                    ? ScreenshotWindowOption.frontmostWindowID(from: windows, bundleIdentifier: bundleIdentifier)
                    : nil)
                // 選んだウィンドウが閉じていて次の候補がまだなければ、未設定に戻して待つ。
                automaticallySelectedScreenshotSource = selectedWindowID.map { .window($0) }
                screenshotCaptureSource = automaticallySelectedScreenshotSource ?? .none
                refreshAvailableWindows()
            }
        }
    }

    /// 未設定か、自動で選んだ `windowID` のままなら、自動選択を続けてよい。それ以外はユーザーが選んでいる。
    package func canSelectMeetingWindow(replacing windowID: CGWindowID?) -> Bool {
        !Task.isCancelled
            && (screenshotCaptureSource == .none || screenshotCaptureSource == windowID.map { .window($0) })
    }

    @concurrent nonisolated static func windowsOnScreen(
        checking windowID: CGWindowID?
    ) async -> (windows: [ScreenshotWindowOption.Snapshot], windowExists: Bool) {
        (ScreenshotWindowOption.Snapshot.onScreen(), windowID.map(ScreenshotWindowOption.Snapshot.exists) ?? false)
    }

    package func updateAutomaticScreenshotProcessingSettings() {
        guard isListening, screenshotCaptureSource.isSelected else { return }
        let intervalSeconds = settings.automaticScreenshotIntervalSeconds
        let usesAdaptiveInterval = settings.automaticScreenshotAdaptiveIntervalEnabled
        let changeThresholdRatio = settings.automaticScreenshotChangeThresholdRatio
        let detectsChangesInSharedContentOnly = settings.automaticScreenshotDetectChangesInSharedRegionOnly
        let cropsToSharedContent = settings.automaticScreenshotCropToSharedRegion
        automaticScreenshotCaptureControl.enqueue { capture in
            await capture.updateSettings(
                intervalSeconds: intervalSeconds,
                usesAdaptiveInterval: usesAdaptiveInterval,
                changeThresholdRatio: changeThresholdRatio,
                detectsChangesInSharedContentOnly: detectsChangesInSharedContentOnly,
                cropsToSharedContent: cropsToSharedContent
            )
        }
    }

    package func syncAutomaticScreenshotCaptureState() {
        if isListening, screenshotCaptureSource.isSelected {
            startAutomaticScreenshotCapture()
        } else {
            stopAutomaticScreenshotCapture()
        }
    }

    package func startAutomaticScreenshotCapture() {
        guard let meetingId = activeMeetingIdForSessionControls,
              let dbQueue = activeDbQueueForSessionControls
        else { return }
        let request = AutomaticScreenshotCaptureRequest(
            source: screenshotCaptureSource,
            intervalSeconds: settings.automaticScreenshotIntervalSeconds,
            usesAdaptiveInterval: settings.automaticScreenshotAdaptiveIntervalEnabled,
            changeThresholdRatio: settings.automaticScreenshotChangeThresholdRatio,
            detectsChangesInSharedContentOnly: settings.automaticScreenshotDetectChangesInSharedRegionOnly,
            cropsToSharedContent: settings.automaticScreenshotCropToSharedRegion,
            meetingID: meetingId,
            sessionID: readContext()?.sessionID,
            dbQueue: dbQueue, contentProvider: screenshotImageLoader.contentProvider,
            onPersisted: { [weak self] record in
                self?.screenshotStore.upsert(record)
            },
            onFailure: { [weak self] error in
                guard let self, self.isListening else { return }
                self.setErrorMessage(L10n.screenshotCaptureFailed(error.localizedDescription), meetingId: meetingId)
            }
        )
        automaticScreenshotCaptureControl.enqueue { capture in
            await capture.start(request)
        }
    }

    @discardableResult
    package func stopAutomaticScreenshotCapture() -> Task<Void, Never> {
        automaticScreenshotCaptureControl.stop()
    }

    package func deleteScreenshot(_ screenshot: MeetingScreenshotRecord) {
        deleteScreenshots(ids: [screenshot.id], meetingId: screenshot.meetingId)
    }

    package func deleteScreenshots(ids: Set<UUID>) {
        guard let meetingId = currentMeetingId else { return }
        deleteScreenshots(ids: ids, meetingId: meetingId)
    }

    package func deleteScreenshots(ids: Set<UUID>, meetingId: UUID) {
        guard !ids.isEmpty,
              !isSummaryGenerating,
              !isDeletingScreenshots,
              let dbQueue = activeDbQueueForSessionControls else { return }
        let workspaceURL = currentWorkspaceURL
        let screenshotIds = ids
        let imageLoader = screenshotImageLoader
        isDeletingScreenshots = true
        Task { [weak self] in
            defer { self?.isDeletingScreenshots = false }
            do {
                let deletedScreenshots = try await MeetingWriteStore(database: dbQueue).deleteScreenshots(
                    ids: screenshotIds,
                    meetingId: meetingId
                )
                guard !deletedScreenshots.isEmpty else { return }
                for screenshot in deletedScreenshots {
                    await imageLoader.remove(screenshotID: screenshot.id)
                }
                if let workspaceURL {
                    do {
                        try await Self.deleteExportedScreenshots(workspaceURL: workspaceURL, screenshots: deletedScreenshots)
                    } catch {
                        screenshotCaptureLogger.error("Failed to delete exported screenshots from the Workspace")
                        FeatureErrorReporter.capture(error, context: ["source": "deleteExportedScreenshots"])
                    }
                }
                guard let self, self.currentMeetingId == meetingId else { return }
                let deletedIds = Set(deletedScreenshots.map(\.id))
                self.screenshotStore.remove(ids: deletedIds, meetingID: meetingId)
            } catch {
                screenshotCaptureLogger.error("Failed to delete screenshots")
                FeatureErrorReporter.capture(error, context: ["source": "deleteScreenshots"])
            }
        }
    }

    package func downloadScreenshot(_ screenshot: MeetingScreenshotRecord) {
        let contentProvider = screenshotImageLoader.contentProvider
        Task { [weak self] in
            do {
                let download = try await Self.prepareDownload(screenshot, contentProvider: contentProvider)
                let panel = NSSavePanel()
                if let contentType = UTType(filenameExtension: download.fileExtension) {
                    panel.allowedContentTypes = [contentType]
                }
                panel.nameFieldStringValue = "screenshot_\(Self.fileDateFormatter.string(from: screenshot.capturedAt)).\(download.fileExtension)"
                panel.begin { [weak self] response in
                    guard response == .OK, let url = panel.url else { return }
                    Task {
                        do {
                            try await Self.writeImage(download.data, to: url)
                        } catch {
                            self?.setErrorMessage(L10n.screenshotDownloadFailed(error.localizedDescription), meetingId: screenshot.meetingId)
                        }
                    }
                }
            } catch {
                self?.setErrorMessage(L10n.screenshotDownloadFailed(error.localizedDescription), meetingId: screenshot.meetingId)
            }
        }
    }

    @concurrent package static func prepareDownload(
        _ screenshot: MeetingScreenshotRecord, contentProvider: ScreenshotContentProvider
    ) async throws -> (data: Data, fileExtension: String) {
        let resolved = try await contentProvider.resolved(screenshot)
        guard let data = resolved.imageData else { throw ScreenshotContentError.unavailable }
        return (data, ImageEncoder.fileExtension(mimeType: resolved.mimeType, data: data))
    }

    package func screenshotOCRState(id: UUID) async -> ScreenshotOCRState {
        guard let dbQueue = currentDbQueue else { return .pending }
        let analysisEnabled = settings.workspaceAISettings.generationSettings.imageAnalysis.enabled
        return await (try? ScreenshotReadStore(database: dbQueue).analysisState(id: id, analysisEnabled: analysisEnabled)) ?? .pending
    }

    @concurrent private static func allWindowSnapshots() async -> [ScreenshotWindowOption.Snapshot] {
        ScreenshotWindowOption.Snapshot.allWindows()
    }

    @concurrent private static func windowTitles(_ snapshot: @Sendable () -> [CGWindowID: String]) async -> [CGWindowID: String] {
        snapshot()
    }

    @concurrent private static func deleteExportedScreenshots(workspaceURL: URL, screenshots: [MeetingScreenshotRecord]) async throws {
        try ScreenshotExportService.deleteExportedScreenshots(workspaceURL: workspaceURL, screenshots: screenshots)
    }

    @concurrent private static func writeImage(_ bytes: Data, to url: URL) async throws {
        try bytes.write(to: url, options: .atomic)
    }

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return formatter
    }()

    isolated deinit {
        availableWindowsRefreshTask?.cancel()
        meetingWindowSelectionTask?.cancel()
    }
}
