import AppKit
import DahliaDomain
import DahliaFoundation
import SwiftUI

@MainActor
package struct ScreenshotCollectionView: NSViewRepresentable {
    @Environment(\.screenshotImageLoader) private var imageLoaderService
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    package var pageHeader: AnyView?
    package var pageFooter: AnyView?
    package let meetingID: UUID?
    package let screenshots: [MeetingScreenshotRecord]
    package var contentRevision: UInt64?
    package let recordingSessions: [RecordingSessionTimeline]
    package let fallbackTimeBase: Date
    package let minimumItemWidth: Double
    package var contentMaxWidth = ContentWidth.mainDefault.maxWidth
    @Binding var isSelecting: Bool
    package let referencedScreenshotIDs: Set<UUID>
    package let isDeletionDisabled: Bool
    @Binding var selectedScreenshotIDs: Set<UUID>
    package let open: (MeetingScreenshotRecord, CGImage?) -> Void
    package let download: (MeetingScreenshotRecord) -> Void
    package let delete: (MeetingScreenshotRecord) -> Void
    package var activationModifiers: @MainActor () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags }

    package func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    package func makeNSView(context: Context) -> NSScrollView {
        let layout = ScreenshotCollectionLayout()
        layout.minimumItemWidth = minimumItemWidth
        layout.contentMaxWidth = contentMaxWidth

        let collectionView = NSCollectionView()
        collectionView.autoresizingMask = [.width]
        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = false
        collectionView.backgroundColors = [.clear]
        collectionView.register(
            ScreenshotCollectionViewItem.self,
            forItemWithIdentifier: ScreenshotCollectionViewItem.reuseIdentifier
        )
        collectionView.delegate = context.coordinator

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        // detailTopPadding already clears the window header, so skip AppKit's titlebar inset.
        scrollView.automaticallyAdjustsContentInsets = false
        collectionView.frame = scrollView.contentView.bounds
        scrollView.documentView = collectionView

        context.coordinator.installDataSource(on: collectionView)
        context.coordinator.update(parent: self, collectionView: collectionView, layout: layout)
        return scrollView
    }

    package func updateNSView(_ scrollView: NSScrollView, context: Context) {
        _ = dynamicTypeSize
        guard let collectionView = scrollView.documentView as? NSCollectionView,
              let layout = collectionView.collectionViewLayout as? ScreenshotCollectionLayout else { return }
        context.coordinator.update(parent: self, collectionView: collectionView, layout: layout)
    }

    package static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let collectionView = scrollView.documentView as? NSCollectionView else { return }
        coordinator.dismantle(collectionView: collectionView)
    }
}

package extension ScreenshotCollectionView {
    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDelegate {
        private var parent: ScreenshotCollectionView
        private var dataSource: NSCollectionViewDiffableDataSource<Int, UUID>?
        private var currentScreenshotIDs: [UUID] = []
        private var screenshotIndexByID: [UUID: Int] = [:]
        private var currentScreenshotMetadata: [ScreenshotMetadata] = []
        private var currentContentRevision: UInt64?
        private var timestampByID: [UUID: String] = [:]
        private var timestampContext: TimestampContext?
        private var lastPresentationState: PresentationState?
        private var currentMeetingID: UUID?
        private var selectionAnchorID: UUID?
        private var lastBreadcrumbState: BreadcrumbState?
        private var snapshotGeneration: UInt64 = 0
        package private(set) var timestampCacheGeneration: UInt64 = 0
        package private(set) var isDismantled = false

        package var snapshotItemIdentifiers: [UUID] {
            dataSource?.snapshot().itemIdentifiers ?? []
        }

        package init(parent: ScreenshotCollectionView) {
            self.parent = parent
        }

        package func installDataSource(on collectionView: NSCollectionView) {
            for kind in [NSCollectionView.elementKindSectionHeader, NSCollectionView.elementKindSectionFooter] {
                collectionView.register(
                    ScreenshotPageSupplementaryView.self,
                    forSupplementaryViewOfKind: kind,
                    withIdentifier: NSUserInterfaceItemIdentifier(kind)
                )
            }

            dataSource = NSCollectionViewDiffableDataSource<Int, UUID>(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
                MainActor.assumeIsolated {
                    guard let self,
                          !self.isDismantled,
                          let item = collectionView.makeItem(
                              withIdentifier: ScreenshotCollectionViewItem.reuseIdentifier,
                              for: indexPath
                          ) as? ScreenshotCollectionViewItem else { return nil }
                    self.configure(item, id: id)
                    return item
                }
            }
            dataSource?.supplementaryViewProvider = { collectionView, kind, indexPath in
                MainActor.assumeIsolated {
                    guard let layout = collectionView.collectionViewLayout as? ScreenshotCollectionLayout else { return nil }
                    let host = kind == NSCollectionView.elementKindSectionHeader ? layout.pageHeader : layout.pageFooter
                    guard let host else { return nil }
                    guard let container = collectionView.makeSupplementaryView(
                        ofKind: kind,
                        withIdentifier: NSUserInterfaceItemIdentifier(kind),
                        for: indexPath
                    ) as? ScreenshotPageSupplementaryView else { return nil }
                    container.subviews.forEach { $0.removeFromSuperview() }
                    host.frame = container.bounds
                    host.autoresizingMask = [.width, .height]
                    container.addSubview(host)
                    return container
                }
            }
        }

        package func update(
            parent: ScreenshotCollectionView,
            collectionView: NSCollectionView,
            layout: ScreenshotCollectionLayout
        ) {
            guard !isDismantled else { return }
            self.parent = parent
            layout.minimumItemWidth = parent.minimumItemWidth
            layout.contentMaxWidth = parent.contentMaxWidth
            layout.setPageContent(header: parent.pageHeader, footer: parent.pageFooter)

            let screenshots = parent.screenshots
            let ids = screenshots.map(\.id)
            let meetingChanged = currentMeetingID != parent.meetingID
            if meetingChanged || (lastPresentationState?.isSelecting == true && !parent.isSelecting) {
                selectionAnchorID = nil
            }
            let identifierUpdate = Self.identifierUpdate(
                currentIDs: currentScreenshotIDs,
                newIDs: ids
            )
            let metadataChanged = updateProjection(
                screenshots: screenshots,
                ids: ids,
                identifierUpdate: identifierUpdate
            )
            currentMeetingID = parent.meetingID
            updateTimestamps(
                screenshots: screenshots,
                meetingChanged: meetingChanged,
                metadataChanged: metadataChanged,
                identifierUpdate: identifierUpdate
            )

            applySnapshotIfNeeded(
                ids: ids,
                collectionView: collectionView,
                identifierUpdate: identifierUpdate,
                resetsScrollPosition: meetingChanged
            )

            let presentationState = PresentationState(
                isSelecting: parent.isSelecting,
                selectedScreenshotIDs: parent.selectedScreenshotIDs,
                referencedScreenshotIDs: parent.referencedScreenshotIDs,
                isDeletionDisabled: parent.isDeletionDisabled,
                timestampCacheGeneration: timestampCacheGeneration,
                metadataFontSize: NSFont.dahliaSecondary.pointSize
            )
            if Self.requiresVisibleItemUpdate(previous: lastPresentationState, current: presentationState) {
                reconfigureVisibleItems(in: collectionView)
                lastPresentationState = presentationState
            }
            recordBreadcrumbIfNeeded(count: screenshots.count)
        }

        package func dismantle(collectionView: NSCollectionView) {
            isDismantled = true
            snapshotGeneration &+= 1
            for item in collectionView.visibleItems() {
                (item as? ScreenshotCollectionViewItem)?.didEndDisplaying()
            }
            collectionView.delegate = nil
            collectionView.dataSource = nil
            dataSource = nil
            currentScreenshotIDs.removeAll()
            screenshotIndexByID.removeAll()
            currentScreenshotMetadata.removeAll()
            currentContentRevision = nil
            timestampByID.removeAll()
        }

        package func collectionView(
            _: NSCollectionView,
            willDisplay item: NSCollectionViewItem,
            forRepresentedObjectAt indexPath: IndexPath
        ) {
            ApplicationDiagnostics.mark(.screenshots)
            guard let item = item as? ScreenshotCollectionViewItem,
                  let id = dataSource?.itemIdentifier(for: indexPath) else { return }
            configure(item, id: id)
        }

        package func collectionView(
            _: NSCollectionView,
            didEndDisplaying item: NSCollectionViewItem,
            forRepresentedObjectAt _: IndexPath
        ) {
            (item as? ScreenshotCollectionViewItem)?.didEndDisplaying()
        }

        private func applySnapshotIfNeeded(
            ids: [UUID],
            collectionView: NSCollectionView,
            identifierUpdate: IdentifierUpdate,
            resetsScrollPosition: Bool
        ) {
            guard let dataSource else { return }
            switch identifierUpdate {
            case .unchanged:
                if resetsScrollPosition {
                    Self.scrollToTop(collectionView)
                }
                return
            case let .append(appendedIDs):
                snapshotGeneration &+= 1
                var snapshot = dataSource.snapshot()
                if snapshot.sectionIdentifiers.isEmpty {
                    snapshot.appendSections([0])
                }
                snapshot.appendItems(appendedIDs, toSection: 0)
                dataSource.apply(snapshot, animatingDifferences: false)
                return
            case .reset:
                break
            }

            let preservedOrigin = collectionView.enclosingScrollView?.contentView.bounds.origin
            let appliedMeetingID = currentMeetingID
            snapshotGeneration &+= 1
            let appliedSnapshotGeneration = snapshotGeneration
            var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids, toSection: 0)
            dataSource.apply(snapshot, animatingDifferences: false) { [weak self, weak collectionView] in
                guard let self,
                      let collectionView,
                      !self.isDismantled,
                      self.currentMeetingID == appliedMeetingID,
                      self.snapshotGeneration == appliedSnapshotGeneration else { return }
                if resetsScrollPosition {
                    Self.scrollToTop(collectionView)
                } else if let preservedOrigin {
                    Self.scroll(collectionView, to: preservedOrigin)
                }
            }
        }

        private func reconfigureVisibleItems(in collectionView: NSCollectionView) {
            let visibleItems = collectionView.visibleItems().compactMap { $0 as? ScreenshotCollectionViewItem }
            for item in visibleItems {
                guard let id = item.representedScreenshotID else { continue }
                configure(item, id: id)
            }
        }

        private func configure(_ item: ScreenshotCollectionViewItem, id: UUID) {
            guard let screenshot = screenshot(for: id), let timestamp = timestampByID[id] else { return }
            let cropRect = screenshot.cropRect
            let thumbnailProvider: ScreenshotCollectionViewItem.ThumbnailProvider? = if let loader = parent.imageLoaderService {
                { id, hash, data, size in
                    await loader.image(
                        screenshotID: id,
                        contentHash: hash,
                        cropRect: cropRect,
                        data: cropRect == nil ? data : nil,
                        maxPixelSize: size
                    )
                }
            } else {
                nil
            }
            item.configure(
                .init(
                    screenshot: screenshot,
                    timestamp: timestamp,
                    isSelecting: parent.isSelecting,
                    isSelected: parent.selectedScreenshotIDs.contains(id),
                    isReferencedBySummary: parent.referencedScreenshotIDs.contains(id),
                    isDeletionDisabled: parent.isDeletionDisabled
                ),
                thumbnailProvider: thumbnailProvider,
                actions: .init(
                    activate: { [weak self] previewImage in
                        self?.activate(id: id, previewImage: previewImage)
                    },
                    copy: { [weak self] in self?.copy(id: id) },
                    download: { [weak self] in self?.download(id: id) },
                    delete: { [weak self] in self?.delete(id: id) }
                )
            )
        }

        package func activate(id: UUID, previewImage: CGImage?, modifiers overrideModifiers: NSEvent.ModifierFlags? = nil) {
            let modifiers = overrideModifiers ?? parent.activationModifiers()
            guard let screenshot = screenshot(for: id), let end = screenshotIndexByID[id] else { return }
            if parent.isSelecting || modifiers.contains(.command) || modifiers.contains(.shift) {
                guard !parent.isDeletionDisabled else { return }
                guard !parent.referencedScreenshotIDs.contains(id) else { return }
                parent.isSelecting = true
                if modifiers.contains(.shift) {
                    let anchorIndex = selectionAnchorID.flatMap { screenshotIndexByID[$0] }
                    let anchor = anchorIndex ?? end
                    let range = Set(currentScreenshotIDs[min(anchor, end) ... max(anchor, end)])
                        .subtracting(parent.referencedScreenshotIDs)
                    parent.selectedScreenshotIDs = modifiers.contains(.command)
                        ? parent.selectedScreenshotIDs.union(range) : range
                    if anchorIndex == nil { selectionAnchorID = id }
                } else if parent.selectedScreenshotIDs.contains(id) {
                    parent.selectedScreenshotIDs.remove(id)
                    selectionAnchorID = id
                } else {
                    parent.selectedScreenshotIDs.insert(id)
                    selectionAnchorID = id
                }
            } else {
                selectionAnchorID = id
                parent.open(screenshot, previewImage)
            }
        }

        private func download(id: UUID) {
            guard let screenshot = screenshot(for: id) else { return }
            parent.download(screenshot)
        }

        private func copy(id: UUID) {
            guard let screenshot = screenshot(for: id) else { return }
            Task {
                await ScreenshotPasteboardWriter.write(
                    screenshot,
                    contentProvider: parent.imageLoaderService?.contentProvider ?? ScreenshotContentProvider()
                )
            }
        }

        private func delete(id: UUID) {
            guard let screenshot = screenshot(for: id) else { return }
            parent.delete(screenshot)
        }

        private func screenshot(for id: UUID) -> MeetingScreenshotRecord? {
            guard let index = screenshotIndexByID[id],
                  parent.screenshots.indices.contains(index),
                  parent.screenshots[index].id == id else { return nil }
            return parent.screenshots[index]
        }

        private func timestamp(for screenshot: MeetingScreenshotRecord) -> String {
            Formatters.elapsedHHmmss(
                at: screenshot.capturedAt,
                sessionId: screenshot.sessionId,
                sessions: parent.recordingSessions,
                fallbackTimeBase: parent.fallbackTimeBase
            )
        }

        private func recordBreadcrumbIfNeeded(count: Int) {
            let state = BreadcrumbState(
                countBucket: Self.countBucket(for: count),
                minimumWidthBucket: Self.minimumWidthBucket(for: parent.minimumItemWidth)
            )
            guard state != lastBreadcrumbState else { return }
            lastBreadcrumbState = state
            FeatureErrorReporter.recordScreenshotCollectionState(
                countBucket: state.countBucket,
                minimumWidthBucket: state.minimumWidthBucket
            )
        }

        private static func scrollToTop(_ collectionView: NSCollectionView) {
            scroll(collectionView, to: .zero)
        }

        private static func scroll(_ collectionView: NSCollectionView, to origin: NSPoint) {
            guard let scrollView = collectionView.enclosingScrollView else { return }
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        package static func countBucket(for count: Int) -> Int {
            switch count {
            case ..<1: 0
            case 1 ..< 10: 1
            case 10 ..< 25: 10
            case 25 ..< 50: 25
            case 50 ..< 100: 50
            default: (count / 100) * 100
            }
        }

        package static func minimumWidthBucket(for width: Double) -> Int {
            Int((width / 10).rounded()) * 10
        }

        package static func requiresVisibleItemUpdate(
            previous: PresentationState?,
            current: PresentationState
        ) -> Bool {
            previous != current
        }

        package struct PresentationState: Equatable {
            package let isSelecting: Bool
            package let selectedScreenshotIDs: Set<UUID>
            package let referencedScreenshotIDs: Set<UUID>
            package let isDeletionDisabled: Bool
            package let timestampCacheGeneration: UInt64
            package let metadataFontSize: CGFloat

        }

        private struct TimestampContext: Equatable {
            package let recordingSessions: [RecordingSessionTimeline]
            package let fallbackTimeBase: Date

        }

        private struct ScreenshotMetadata: Equatable {
            package let id: UUID
            package let sessionID: UUID?
            package let capturedAt: Date
            package let imageIdentity: ScreenshotImageContentIdentity

            package init(_ screenshot: MeetingScreenshotRecord) {
                id = screenshot.id
                sessionID = screenshot.sessionId
                capturedAt = screenshot.capturedAt
                imageIdentity = ScreenshotImageContentIdentity(screenshot)
            }
        }

        private struct BreadcrumbState: Equatable {
            package let countBucket: Int
            package let minimumWidthBucket: Int

        }
    }
}

package extension ScreenshotCollectionView.Coordinator {
    enum IdentifierUpdate: Equatable {
        case unchanged
        case append([UUID])
        case reset
    }

    static func identifierUpdate(currentIDs: [UUID], newIDs: [UUID]) -> IdentifierUpdate {
        guard currentIDs != newIDs else { return .unchanged }
        guard newIDs.count > currentIDs.count,
              newIDs.starts(with: currentIDs) else { return .reset }
        return .append(Array(newIDs.dropFirst(currentIDs.count)))
    }

    private func updateProjection(
        screenshots: [MeetingScreenshotRecord],
        ids: [UUID],
        identifierUpdate: IdentifierUpdate
    ) -> Bool {
        guard Self.shouldRebuildMetadata(
            identifierUpdate: identifierUpdate,
            currentContentRevision: currentContentRevision,
            newContentRevision: parent.contentRevision
        ) else {
            currentScreenshotIDs = ids
            return false
        }

        switch identifierUpdate {
        case let .append(appendedIDs):
            let initialIndex = currentScreenshotIDs.count
            for (offset, id) in appendedIDs.enumerated() {
                screenshotIndexByID[id] = initialIndex + offset
            }
        case .reset:
            screenshotIndexByID = Dictionary(
                uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) }
            )
        case .unchanged:
            break
        }

        let screenshotMetadata = if case let .append(appendedIDs) = identifierUpdate {
            currentScreenshotMetadata
                + screenshots.suffix(appendedIDs.count).map(ScreenshotMetadata.init)
        } else {
            screenshots.map(ScreenshotMetadata.init)
        }
        let changed = currentScreenshotMetadata != screenshotMetadata
        currentScreenshotIDs = ids
        currentScreenshotMetadata = screenshotMetadata
        currentContentRevision = parent.contentRevision
        return changed
    }

    static func shouldRebuildMetadata(
        identifierUpdate: IdentifierUpdate,
        currentContentRevision: UInt64?,
        newContentRevision: UInt64?
    ) -> Bool {
        guard identifierUpdate == .unchanged,
              let newContentRevision else { return true }
        return currentContentRevision != newContentRevision
    }

    private func updateTimestamps(
        screenshots: [MeetingScreenshotRecord],
        meetingChanged: Bool,
        metadataChanged: Bool,
        identifierUpdate: IdentifierUpdate
    ) {
        let currentContext = TimestampContext(
            recordingSessions: parent.recordingSessions,
            fallbackTimeBase: parent.fallbackTimeBase
        )
        if case let .append(appendedIDs) = identifierUpdate,
           !meetingChanged,
           timestampContext == currentContext {
            for screenshot in screenshots.suffix(appendedIDs.count) {
                timestampByID[screenshot.id] = timestamp(for: screenshot)
            }
        } else if meetingChanged || metadataChanged || timestampContext != currentContext {
            timestampByID = Dictionary(uniqueKeysWithValues: screenshots.map { ($0.id, timestamp(for: $0)) })
            timestampContext = currentContext
            timestampCacheGeneration &+= 1
        }
    }
}

package final class ScreenshotPageSupplementaryView: NSView, NSCollectionViewElement {}
