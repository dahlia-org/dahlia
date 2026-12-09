import AppKit
import CoreGraphics
import DahliaFoundation
import Foundation

/// MainActor 上で画像全体を比較せず、Data の backing storage から変更を識別する。
///
/// Data を保持するため、旧 storage の解放後に同じアドレスが再利用されても false-equal にはならない。
/// 同じ内容の別 storage は保守的に変更として扱い、stale thumbnail を避ける。
package struct ScreenshotImageContentIdentity: Equatable {
    private static let maximumDirectComparisonByteCount = 64

    private let imageData: Data
    private let contentHash: String?
    private let cropRect: ScreenshotCropRect?
    private let mimeType: String

    package init(_ screenshot: MeetingScreenshotRecord) {
        imageData = screenshot.imageData ?? Data()
        contentHash = screenshot.contentHash
        cropRect = screenshot.cropRect?.validated
        mimeType = screenshot.mimeType
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.mimeType == rhs.mimeType,
              lhs.contentHash == rhs.contentHash,
              lhs.cropRect == rhs.cropRect,
              lhs.imageData.count == rhs.imageData.count else { return false }
        if lhs.imageData.count <= maximumDirectComparisonByteCount {
            return lhs.imageData == rhs.imageData
        }
        return lhs.imageData.withUnsafeBytes { lhsBytes in
            rhs.imageData.withUnsafeBytes { rhsBytes in
                lhsBytes.baseAddress == rhsBytes.baseAddress
            }
        }
    }
}

@MainActor
private final class PassthroughImageView: NSImageView {
    override package func hitTest(_: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
private final class ScreenshotThumbnailButton: NSButton {
    override package func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackgroundColor()
    }

    package func updateBackgroundColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.05).cgColor
        }
    }
}

@MainActor
package final class ScreenshotCollectionViewItem: NSCollectionViewItem {
    package typealias ThumbnailProvider = @Sendable (UUID, String?, Data?, Int) async -> CGImage?

    private enum ThumbnailLoadState {
        case idle
        case loading
        case loaded
        case failed
    }

    package struct Configuration {
        package let screenshot: MeetingScreenshotRecord
        package let timestamp: String
        package let isSelecting: Bool
        package let isSelected: Bool
        package let isReferencedBySummary: Bool
        package let isDeletionDisabled: Bool

    }

    package struct Actions {
        package let activate: (CGImage?) -> Void
        package let copy: () -> Void
        package let download: () -> Void
        package let delete: () -> Void

    }

    package struct RenderedState: Equatable {
        package let isThumbnailEnabled: Bool
        package let isLockVisible: Bool
        package let selectionSymbolName: String?
        package let isCopyHidden: Bool
        package let isDeleteHidden: Bool
        package let isDeleteEnabled: Bool

    }

    package nonisolated static let reuseIdentifier = NSUserInterfaceItemIdentifier("ScreenshotCollectionViewItem")

    private let thumbnailButton = ScreenshotThumbnailButton()
    private let timestampLabel = NSTextField(labelWithString: "")
    private let lockImageView = NSImageView()
    private let selectionImageView = PassthroughImageView()
    private let copyButton = NSButton()
    private let downloadButton = NSButton()
    private let deleteButton = NSButton()
    private var thumbnailTask: Task<Void, Never>?
    private var thumbnailLoadState = ThumbnailLoadState.idle
    private var loadGeneration: UInt64 = 0
    private var activationHandler: ((CGImage?) -> Void)?
    private var copyHandler: (() -> Void)?
    private var downloadHandler: (() -> Void)?
    private var deleteHandler: (() -> Void)?
    private var representedImageIdentity: ScreenshotImageContentIdentity?
    private var loadedThumbnailImage: CGImage?

    package private(set) var representedScreenshotID: UUID?
    package private(set) var renderedState: RenderedState?
    package var loadedThumbnailSize: NSSize? { thumbnailButton.image?.size }
    package var isLoadingThumbnail: Bool { thumbnailTask != nil }
    package var hasCallbacks: Bool {
        activationHandler != nil || copyHandler != nil || downloadHandler != nil || deleteHandler != nil
    }

    package var selectionIndicatorAcceptsHitTesting: Bool { selectionImageView.hitTest(.zero) != nil }
    package var selectionIndicatorIsAccessibilityElement: Bool { selectionImageView.isAccessibilityElement() }

    override package func loadView() {
        let rootView = NSBox()
        rootView.boxType = .custom
        rootView.borderWidth = 0
        rootView.cornerRadius = DahliaDesign.Media.cornerRadius
        rootView.fillColor = NSColor.labelColor.withAlphaComponent(0.05)
        rootView.contentViewMargins = NSSize(width: 6, height: 6)

        configureThumbnailButton()
        configureMetadataControls()

        let metadataStack = NSStackView(views: [timestampLabel, lockImageView, copyButton, downloadButton, deleteButton])
        metadataStack.orientation = .horizontal
        metadataStack.alignment = .centerY
        metadataStack.spacing = 6
        timestampLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timestampLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let contentStack = NSStackView(views: [thumbnailButton, metadataStack])
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 4
        contentStack.distribution = .fill

        selectionImageView.translatesAutoresizingMaskIntoConstraints = false
        selectionImageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: DahliaTypography.size(offset: 6), weight: .semibold)
        selectionImageView.setAccessibilityElement(false)

        rootView.addSubview(contentStack)
        rootView.addSubview(selectionImageView)
        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 6),
            contentStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -6),
            contentStack.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 6),
            contentStack.bottomAnchor.constraint(equalTo: rootView.bottomAnchor, constant: -6),
            thumbnailButton.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            thumbnailButton.heightAnchor.constraint(equalTo: thumbnailButton.widthAnchor, multiplier: 9 / 16),
            metadataStack.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            selectionImageView.topAnchor.constraint(equalTo: thumbnailButton.topAnchor, constant: 8),
            selectionImageView.trailingAnchor.constraint(equalTo: thumbnailButton.trailingAnchor, constant: -8),
        ])
        view = rootView
    }

    override package func prepareForReuse() {
        super.prepareForReuse()
        releaseRepresentedContent()
    }

    package func didEndDisplaying() {
        releaseRepresentedContent()
    }

    private func releaseRepresentedContent() {
        releaseThumbnail()
        representedScreenshotID = nil
        representedImageIdentity = nil
        renderedState = nil
        activationHandler = nil
        copyHandler = nil
        downloadHandler = nil
        deleteHandler = nil
        timestampLabel.stringValue = ""
        lockImageView.isHidden = true
        selectionImageView.isHidden = true
        selectionImageView.image = nil
    }

    package func configure(
        _ configuration: Configuration,
        thumbnailProvider: ThumbnailProvider? = nil,
        actions: Actions
    ) {
        loadViewIfNeeded()
        let thumbnailProvider = thumbnailProvider ?? defaultThumbnailProvider
        let screenshot = configuration.screenshot
        let imageIdentity = ScreenshotImageContentIdentity(screenshot)
        let shouldStartThumbnailLoad = representedScreenshotID != screenshot.id
            || representedImageIdentity != imageIdentity
            || thumbnailLoadState == .idle
        representedScreenshotID = screenshot.id
        representedImageIdentity = imageIdentity
        timestampLabel.stringValue = configuration.timestamp
        timestampLabel.toolTip = configuration.timestamp
        timestampLabel.font = .dahliaSecondary
        activationHandler = actions.activate
        copyHandler = actions.copy
        downloadHandler = actions.download
        deleteHandler = actions.delete

        thumbnailButton.isEnabled = !configuration.isSelecting || !configuration.isReferencedBySummary
        let accessibilityLabel = if configuration.isSelecting, configuration.isReferencedBySummary {
            L10n.screenshotUsedInSummary
        } else if configuration.isSelecting {
            L10n.select
        } else {
            L10n.open
        }
        thumbnailButton.setAccessibilityLabel(accessibilityLabel)
        thumbnailButton.setAccessibilityValue(configuration.isSelected ? L10n.selected : "")

        lockImageView.isHidden = !configuration.isReferencedBySummary
        selectionImageView.isHidden = !configuration.isSelecting
        var selectionSymbolName: String?
        if configuration.isSelecting {
            let symbolName = if configuration.isReferencedBySummary {
                "lock.circle.fill"
            } else if configuration.isSelected {
                "checkmark.circle.fill"
            } else {
                "circle"
            }
            selectionSymbolName = symbolName
            selectionImageView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            selectionImageView.contentTintColor = configuration.isReferencedBySummary || !configuration.isSelected
                ? .secondaryLabelColor
                : .controlAccentColor
        }

        copyButton.isHidden = configuration.isSelecting
        downloadButton.isHidden = configuration.isSelecting
        deleteButton.isHidden = configuration.isSelecting
        deleteButton.isEnabled = !configuration.isReferencedBySummary && !configuration.isDeletionDisabled
        deleteButton.toolTip = configuration.isReferencedBySummary ? L10n.screenshotUsedInSummary : L10n.delete
        renderedState = RenderedState(
            isThumbnailEnabled: thumbnailButton.isEnabled,
            isLockVisible: !lockImageView.isHidden,
            selectionSymbolName: selectionSymbolName,
            isCopyHidden: copyButton.isHidden,
            isDeleteHidden: deleteButton.isHidden,
            isDeleteEnabled: deleteButton.isEnabled
        )
        if shouldStartThumbnailLoad {
            startThumbnailLoad(for: screenshot, provider: thumbnailProvider)
        }
    }

    private func releaseThumbnail() {
        thumbnailTask?.cancel()
        thumbnailTask = nil
        thumbnailLoadState = .idle
        loadGeneration &+= 1
        loadedThumbnailImage = nil
        thumbnailButton.image = nil
    }

    private func configureThumbnailButton() {
        thumbnailButton.translatesAutoresizingMaskIntoConstraints = false
        thumbnailButton.isBordered = false
        thumbnailButton.imagePosition = .imageOnly
        thumbnailButton.imageScaling = .scaleProportionallyUpOrDown
        thumbnailButton.target = self
        thumbnailButton.action = #selector(activateThumbnail)
        thumbnailButton.wantsLayer = true
        thumbnailButton.layer?.cornerRadius = DahliaDesign.Highlight.compactCornerRadius
        thumbnailButton.layer?.masksToBounds = true
        thumbnailButton.updateBackgroundColor()
        configureContextMenu()
    }

    private func configureMetadataControls() {
        timestampLabel.font = .dahliaSecondary
        timestampLabel.textColor = DahliaDesign.secondaryTextNSColor
        timestampLabel.lineBreakMode = .byTruncatingTail

        lockImageView.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: L10n.screenshotUsedInSummary)
        lockImageView.contentTintColor = .secondaryLabelColor
        lockImageView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: DahliaTypography.size(offset: -2), weight: .regular)

        configureIconButton(copyButton, symbolName: "doc.on.doc", label: L10n.copyImage, action: #selector(copyScreenshot))
        configureIconButton(downloadButton, symbolName: "arrow.down.circle", label: L10n.download, action: #selector(downloadScreenshot))
        configureIconButton(deleteButton, symbolName: "trash", label: L10n.delete, action: #selector(deleteScreenshot))
        deleteButton.contentTintColor = .secondaryLabelColor
    }

    private func configureIconButton(_ button: NSButton, symbolName: String, label: String, action: Selector) {
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.target = self
        button.action = action
        button.toolTip = label
        button.setAccessibilityLabel(label)
    }

    private func configureContextMenu() {
        let menu = NSMenu()
        let copyItem = NSMenuItem(
            title: L10n.copyImage,
            action: #selector(copyScreenshot),
            keyEquivalent: ""
        )
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: L10n.copyImage)
        copyItem.target = self
        menu.addItem(copyItem)
        thumbnailButton.menu = menu
    }

    private func startThumbnailLoad(for screenshot: MeetingScreenshotRecord, provider: @escaping ThumbnailProvider) {
        releaseThumbnail()
        thumbnailLoadState = .loading
        let generation = loadGeneration
        let screenshotID = screenshot.id
        let requestedAt = SuspendingClock.now
        thumbnailTask = Task { [weak self] in
            let image = await provider(
                screenshotID,
                screenshot.contentHash,
                screenshot.imageData,
                ScreenshotGridSizing.maximumThumbnailPixelSize
            )
            guard let self,
                  self.loadGeneration == generation,
                  self.representedScreenshotID == screenshotID else { return }
            self.thumbnailTask = nil
            guard !Task.isCancelled else { return }
            guard let image else {
                self.thumbnailLoadState = .failed
                return
            }
            self.thumbnailLoadState = .loaded
            self.loadedThumbnailImage = image
            self.thumbnailButton.image = NSImage(
                cgImage: image,
                size: NSSize(width: image.width, height: image.height)
            )
            ApplicationDiagnostics.recordLatency(.screenshots, since: requestedAt)
        }
    }

    private lazy var defaultThumbnailProvider: ThumbnailProvider =
        { [loader = ScreenshotImageLoader()] screenshotID, contentHash, data, maxPixelSize in
            await loader.image(
                screenshotID: screenshotID,
                contentHash: contentHash,
                data: data,
                maxPixelSize: maxPixelSize
            )
        }

    @objc private func activateThumbnail() {
        activationHandler?(loadedThumbnailImage)
    }

    @objc private func copyScreenshot() {
        copyHandler?()
    }

    @objc private func downloadScreenshot() {
        downloadHandler?()
    }

    @objc private func deleteScreenshot() {
        deleteHandler?()
    }
}
