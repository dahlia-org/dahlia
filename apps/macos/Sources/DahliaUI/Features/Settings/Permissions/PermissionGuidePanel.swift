import AppKit
import DahliaFoundation
import SwiftUI

@MainActor
enum PermissionGuidePanel {
    static func makePanel(
        _ permission: AppPermission,
        width: CGFloat = 410,
        preferences: PreferencesStore,
        dismiss: @escaping () -> Void
    ) -> NSPanel {
        let content = NSHostingView(rootView: PermissionGuideContent(permission: permission, dismiss: dismiss)
            .frame(width: width)
            .dahliaAppearance()
            .environment(preferences))
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: content.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = content
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    static func present(_ permission: AppPermission, from source: CGPoint?, preferences: PreferencesStore, model: PermissionGuideModel) async {
        let dismiss = { model.guidedPermission = nil }
        var panel = makePanel(permission, preferences: preferences, dismiss: dismiss)
        defer {
            panel.orderOut(nil)
            if model.visibleGuide == permission { model.visibleGuide = nil }
        }

        let workspace = NSWorkspace.shared
        let launchDeadline = ContinuousClock.now + .seconds(5)
        var nextCheck = ContinuousClock.now
        let deadline = ContinuousClock.now + .seconds(120)
        while !Task.isCancelled, deadline > .now {
            if let app = workspace.frontmostApplication, app.bundleIdentifier == "com.apple.systempreferences",
               let bounds = await settingsBounds(pid: app.processIdentifier),
               let primary = NSScreen.screens.first {
                guard !Task.isCancelled, workspace.frontmostApplication == app else { return }
                let window = CGRect(x: bounds.minX, y: primary.frame.maxY - bounds.maxY, width: bounds.width, height: bounds.height)
                let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: window.midX, y: window.midY)) } ?? primary
                let placement = fit(&panel, window: window, visible: screen.visibleFrame) { width in
                    makePanel(permission, width: width, preferences: preferences, dismiss: dismiss)
                }
                guard let origin = placement else { return }
                if !panel.isVisible {
                    let start = source.flatMap { screen.visibleFrame.contains($0) ? $0 : nil }
                    model.visibleGuide = permission
                    await reveal(panel, from: start, at: origin, reduceMotion: workspace.accessibilityDisplayShouldReduceMotion)
                    guard !Task.isCancelled, workspace.frontmostApplication == app else { return }
                } else if panel.frame.origin != origin {
                    panel.setFrameOrigin(origin)
                }
                if nextCheck <= .now {
                    switch await model.checkGuide(permission) {
                    case .wait:
                        nextCheck = .now + .seconds(1)
                    case .dismiss:
                        return
                    case .returnToDahlia:
                        if workspace.frontmostApplication == app { NSApp.activate() }
                        return
                    }
                }
            } else if panel.isVisible || launchDeadline <= .now {
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private static func reveal(_ panel: NSPanel, from source: CGPoint?, at origin: CGPoint, reduceMotion: Bool) async {
        let target = CGRect(origin: origin, size: panel.frame.size)
        let start = revealOrigin(source: source, target: target, reduceMotion: reduceMotion)
        panel.setFrameOrigin(start)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.15 : 0.52
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.24, 1)
            panel.animator().alphaValue = 1
            if start != origin { panel.animator().setFrame(target, display: true) }
        }
    }

    static func revealOrigin(source: CGPoint?, target: CGRect, reduceMotion: Bool) -> CGPoint {
        guard !reduceMotion else { return target.origin }
        guard let source else { return target.offsetBy(dx: 0, dy: 18).origin }
        return CGPoint(x: source.x - target.width / 2, y: source.y - target.height / 2 + 12)
    }

    @concurrent
    private static func settingsBounds(pid: pid_t) async -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        for window in windows where window[kCGWindowOwnerPID as String] as? pid_t == pid
            && window[kCGWindowLayer as String] as? Int == 0 {
            if let bounds = window[kCGWindowBounds as String] as? [String: Any],
               let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.width > 500, rect.height > 350 {
                return rect
            }
        }
        return nil
    }

    static func fit(_ panel: inout NSPanel, window: CGRect, visible: CGRect, make: (CGFloat) -> NSPanel) -> CGPoint? {
        if let point = origin(window: window, visible: visible, size: panel.frame.size) { return point }
        // Wrapped instructions can make the compact panel taller than the standard panel.
        let alternate = make(panel.frame.width == 260 ? 410 : 260)
        guard let point = origin(window: window, visible: visible, size: alternate.frame.size) else { return nil }
        panel.orderOut(nil)
        panel = alternate
        return point
    }

    static func origin(window: CGRect, visible: CGRect, size: CGSize) -> CGPoint? {
        let x = max(visible.minX, min(window.maxX - size.width - 10, visible.maxX - size.width))
        let y = max(visible.minY, min(window.minY, visible.maxY - size.height))
        return [
            CGPoint(x: x, y: window.minY - size.height - 8),
            CGPoint(x: window.maxX + 8, y: y),
            CGPoint(x: window.minX - 8 - size.width, y: y),
            CGPoint(x: x, y: window.maxY + 8),
        ].first { visible.contains(CGRect(origin: $0, size: size)) }
    }
}

private struct PermissionGuideContent: View {
    let permission: AppPermission
    let dismiss: () -> Void
    @Environment(\.dahliaColorTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: supportsDrag ? "arrowshape.up.fill" : permission.systemImage)
                    .font(.dahliaTitle.bold())
                    .frame(width: 32)
                    .foregroundStyle(Color(nsColor: DahliaDesign.Accent.fill(theme)))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.dahliaHeadline)
                    Text(detail).font(.dahliaSecondary).foregroundStyle(DahliaDesign.secondaryTextColor)
                }
                Spacer(minLength: 0)
                Button(L10n.close, systemImage: "xmark.circle.fill", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(L10n.close)
            }
            if supportsDrag {
                HStack {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 32, height: 32)
                    Text(Bundle.main.bundleURL.deletingPathExtension().lastPathComponent)
                        .font(.dahliaHeadline)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(DahliaDesign.secondaryButtonBackgroundColor(for: .normal), in: .rect(cornerRadius: DahliaDesign.Card.compactCornerRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: DahliaDesign.Card.compactCornerRadius)
                        .strokeBorder(DahliaDesign.primaryTextColor.opacity(0.12))
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .accessibilityElement(children: .combine)
                .accessibilityHint(title)
            }
        }
        .padding(14)
        .foregroundStyle(DahliaDesign.primaryTextColor)
        .background(.dahliaWindowBackground, in: .rect(cornerRadius: DahliaDesign.Card.regularCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Card.regularCornerRadius)
                .strokeBorder(DahliaDesign.primaryTextColor.opacity(0.2))
                .allowsHitTesting(false)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var supportsDrag: Bool { permission == .systemAudio || permission == .screenRecording }

    private var title: String {
        switch permission {
        case .systemAudio: L10n.permissionGuideDragAudio
        case .screenRecording: L10n.permissionGuideDragScreen
        case .microphone, .calendar: permission.title
        }
    }

    private var detail: String {
        switch permission {
        case .systemAudio, .screenRecording: L10n.permissionGuideAlternative
        case .microphone: L10n.permissionGuideEnable
        case .calendar: L10n.permissionGuideCalendar
        }
    }
}
