import CoreServices
import Foundation

/// `_dahlia/transcripts/` ディレクトリを FSEvents で監視する。
package final class TranscriptFileWatcher: Sendable {
    package let dbQueue: any WriteDatabase
    private let workspaceURL: URL
    private nonisolated(unsafe) var streamRef: FSEventStreamRef?
    private let callbackQueue = DispatchQueue(label: "com.dahlia.transcript-file-watcher", qos: .utility)

    package init(dbQueue: any WriteDatabase, workspaceURL: URL) {
        self.dbQueue = dbQueue
        self.workspaceURL = workspaceURL
    }

    package func startMonitoring() {
        stopMonitoring()

        let transcriptsDir = TranscriptExportService.transcriptsDirectoryURL(in: workspaceURL)
        try? FileManager.default.createDirectory(at: transcriptsDir, withIntermediateDirectories: true)

        let pathsToWatch = [transcriptsDir.path as CFString] as CFArray
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            transcriptFileWatcherCallback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            1.0,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents)
        ) else { return }

        streamRef = stream
        FSEventStreamSetDispatchQueue(stream, callbackQueue)
        FSEventStreamStart(stream)
    }

    package func stopMonitoring() {
        guard let stream = streamRef else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        streamRef = nil
    }

    deinit {
        stopMonitoring()
    }

    fileprivate func handleFileSystemEvent() {
        // 将来の拡張用: ファイル変更イベントのハンドリング
    }
}

// MARK: - FSEvents C コールバック

private func transcriptFileWatcherCallback(
    streamRef _: ConstFSEventStreamRef,
    clientCallBackInfo: UnsafeMutableRawPointer?,
    numEvents: Int,
    eventPaths _: UnsafeMutableRawPointer,
    eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    eventIds _: UnsafePointer<FSEventStreamEventId>
) {
    guard let clientCallBackInfo else { return }
    let watcher = Unmanaged<TranscriptFileWatcher>.fromOpaque(clientCallBackInfo).takeUnretainedValue()

    for i in 0 ..< numEvents where eventFlags[i] & UInt32(kFSEventStreamEventFlagItemRemoved) != 0 {
        watcher.handleFileSystemEvent()
        return
    }
}
