import CryptoKit
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Observation

extension GoogleCalendarStore {
    package func waitForEventsCacheWrite() async {
        await eventsCacheWriteTask?.value
    }

    private func eventsCachePrefix(for provider: GoogleCalendarProvider) -> String {
        "\(AppAccount.key)-\(provider.storageKey)-"
    }

    func eventsCacheURL() -> URL? {
        guard let session = currentSession, session.isAccountIdentityVerified else { return nil }
        let accountID = session.account.id
        let principal = SHA256.hash(data: Data(accountID.utf8)).map { String(format: "%02x", $0) }.joined()
        return eventsCacheDirectory?.appending(path: "\(eventsCachePrefix(for: provider ?? .unassigned))\(principal).json")
    }

    /// Writes and route-specific removals share the same ordered lane off MainActor.
    func writeEventsCache(_ events: [CalendarEvent]?) {
        guard let events else {
            cachedEventsSnapshot = nil
            removeEventsCache(for: provider ?? .unassigned)
            return
        }
        guard let directory = eventsCacheDirectory, let url = eventsCacheURL(), cachedEventsSnapshot != events else { return }
        cachedEventsSnapshot = events
        enqueueEventsCacheOperation { cache in
            await cache.write(events, directory: directory, url: url)
        }
    }

    func removeEventsCache(for provider: GoogleCalendarProvider) {
        guard let directory = eventsCacheDirectory else { return }
        let prefix = eventsCachePrefix(for: provider)
        enqueueEventsCacheOperation { cache in
            await cache.remove(directory: directory, prefix: prefix)
        }
    }

    private func enqueueEventsCacheOperation(_ operation: @escaping @Sendable (CalendarEventsCache) async -> Void) {
        let previousTask = eventsCacheWriteTask
        let cache = eventsCache
        eventsCacheWriteTask = Task {
            await previousTask?.value
            await operation(cache)
        }
    }
}
