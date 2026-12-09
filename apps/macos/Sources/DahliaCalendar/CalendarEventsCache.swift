import DahliaFoundation
import Foundation

/// Disposable calendar snapshots; all disk access is confined to this worker.
actor CalendarEventsCache {
    func read(at url: URL) -> [CalendarEvent] {
        guard let data = try? Data(contentsOf: url),
              let events = try? JSONDecoder().decode([CalendarEvent].self, from: data) else { return [] }
        return events
    }

    func write(_ events: [CalendarEvent], directory: URL, url: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(events).write(to: url, options: .atomic)
        } catch {
            // This cache is best effort; the authenticated provider remains the source of truth.
        }
    }

    func remove(directory: URL, prefix: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.lastPathComponent.hasPrefix(prefix) && file.pathExtension == "json" {
            // A missing or unwritable snapshot never blocks sign-out or the next authenticated refresh.
            try? FileManager.default.removeItem(at: file)
        }
    }
}
