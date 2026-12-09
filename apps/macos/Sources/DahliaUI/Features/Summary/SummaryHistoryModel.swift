import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor @Observable
package final class SummaryHistoryModel {
    package init() {}

    package private(set) var versions: [SummaryVersion] = []
    package private(set) var nextCursor: String?
    package private(set) var currentVersion: Int?
    /// The unrequested first page failed. The view offers a retry without reporting an error over the summary.
    package private(set) var isUnavailable = false
    private var loadedDocument: SummaryDocument?
    private var loadedVersion: Int?
    package var document: SummaryDocument? { loadedVersion == selectedVersion ? loadedDocument : nil }
    private var loadGeneration = 0
    private var pageError: String?
    private var selectionError: String?
    private var promotionError: String?
    package var error: String? { promotionError ?? pageError ?? selectionError }
    package private(set) var isLoading = false
    package private(set) var isPromoting = false
    package var selectedVersion: Int?

    package func load(meetingID: UUID, store: SummaryHistoryStore, more: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        pageError = nil
        if !more { isUnavailable = false }
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let page = try await store.page(meetingID: meetingID, before: more ? nextCursor : nil)
            try Task.checkCancellation()
            guard generation == loadGeneration else { return }
            versions = more ? versions + page.items : page.items
            nextCursor = page.nextCursor
            if !more { currentVersion = page.currentVersion ?? page.items.first?.version }
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            // The first page loads unasked; its failure (an offline Server Account) must not sit above a readable summary.
            if more { self.pageError = error.localizedDescription } else { isUnavailable = true }
        }
    }

    package func select(meetingID: UUID, store: SummaryHistoryStore) async {
        loadedDocument = nil
        loadedVersion = nil
        selectionError = nil
        promotionError = nil
        guard let version = selectedVersion else { return }
        do {
            let loaded = try await store.document(meetingID: meetingID, version: version)
            try Task.checkCancellation()
            guard selectedVersion == version else { return }
            loadedDocument = loaded
            loadedVersion = version
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled, selectedVersion == version { self.selectionError = error.localizedDescription }
        }
    }

    package func promote(meetingID: UUID, store: SummaryHistoryStore) async -> SummaryDocument? {
        guard !isPromoting, let version = selectedVersion, let document else { return nil }
        isPromoting = true
        promotionError = nil
        defer { isPromoting = false }
        do {
            try await store.promote(meetingID: meetingID, version: version)
            selectedVersion = nil
            currentVersion = version
            return document
        } catch {
            promotionError = error.localizedDescription
            return nil
        }
    }
}
