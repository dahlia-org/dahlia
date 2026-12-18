import DahliaFoundation
import SwiftUI

package struct BreadcrumbSwitcher<Icon: View, Options: View>: View {
    package let title: String
    package let icon: Icon
    package var hasExportFolder = false
    package var sectionTitle: String?
    package var arrowEdge: Edge = .bottom
    package let action: (() -> Void)?
    @ViewBuilder let options: Options

    @Environment(\.breadcrumbAncestorIDs) private var ancestorIDs
    @Environment(BreadcrumbHoverSession.self) private var hoverSession
    @State private var hoverID = UUID()
    @State private var isTriggerHovered = false
    @State private var isContentHovered = false
    @State private var isPresented = false

    package var body: some View {
        Button {
            activate(action)
        } label: {
            HStack(spacing: 6) {
                icon
                    .workspaceExportFolderBadge(isVisible: hasExportFolder)
                Text(title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: arrowEdge == .bottom ? nil : .infinity, alignment: .leading)
                if arrowEdge == .trailing {
                    Image(systemName: "chevron.right")
                        .font(.dahliaSecondary)
                        .accessibilityHidden(true)
                }
            }
            .font(arrowEdge == .trailing ? .dahliaBody.bold() : .dahliaBody)
            .foregroundStyle(arrowEdge == .bottom ? Color.secondary : DahliaDesign.sidebarPrimaryTextColor)
            .padding(6)
            .contentShape(.rect)
            .background(
                isTriggerHovered ? DahliaDesign.contentHighlightColor : .clear,
                in: .rect(cornerRadius: DahliaDesign.Highlight.regularCornerRadius)
            )
        }
        .buttonStyle(.plain)
        .allowsWindowActivationEvents(true)
        .onKeyPress(.downArrow) {
            activate()
            return .handled
        }
        .onChange(of: hoverSession.dismissalGeneration) {
            isTriggerHovered = false
            isContentHovered = false
            isPresented = false
            updateHover()
        }
        .onHover {
            isTriggerHovered = $0
            updateHover()
        }
        .accessibilityAction(named: Text(L10n.actions)) { activate() }
        .background {
            BreadcrumbPopover(isPresented: $isPresented, arrowEdge: arrowEdge) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if let sectionTitle {
                            Text(sectionTitle)
                                .font(.dahliaBody)
                                .foregroundStyle(.secondary)
                                .padding(6)
                        }
                        options
                    }
                    .padding(6)
                }
                .frame(width: 280)
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                .environment(hoverSession)
                .environment(\.breadcrumbAncestorIDs, ancestorIDs + [hoverID])
                .onKeyPress(.escape) {
                    hoverSession.dismissAll()
                    return .handled
                }
                .onHover {
                    isContentHovered = $0
                    updateHover()
                }
                .onDisappear {
                    isContentHovered = false
                    updateHover()
                }
            }
        }
        .task(id: hoverSession.isHovered(id: hoverID)) {
            let isHovered = hoverSession.isHovered(id: hoverID)
            if isHovered, isPresented { return }
            do {
                try await Task.sleep(for: .milliseconds(isHovered ? 300 : 150))
                isPresented = isHovered
            } catch {}
        }
        .onDisappear {
            hoverSession.update(id: hoverID, ancestors: ancestorIDs, isHovered: false)
        }
    }

    private func activate(_ action: (() -> Void)? = nil) {
        isTriggerHovered = hoverSession.activate(id: hoverID, ancestors: ancestorIDs, action: action)
        isPresented = isTriggerHovered
    }

    private func updateHover() {
        hoverSession.update(id: hoverID, ancestors: ancestorIDs, isHovered: isTriggerHovered || isContentHovered)
    }

    package init(
        title: String,
        icon: Icon,
        hasExportFolder: Bool = false,
        sectionTitle: String? = nil,
        arrowEdge: Edge = .bottom,
        action: (() -> Void)? = nil,
        @ViewBuilder options: () -> Options
    ) {
        self.title = title
        self.icon = icon
        self.hasExportFolder = hasExportFolder
        self.sectionTitle = sectionTitle
        self.arrowEdge = arrowEdge
        self.action = action
        self.options = options()
    }
}

package extension BreadcrumbSwitcher where Icon == Image {
    init(
        title: String,
        systemImage: String,
        hasExportFolder: Bool = false,
        sectionTitle: String? = nil,
        arrowEdge: Edge = .bottom,
        action: (() -> Void)? = nil,
        @ViewBuilder options: () -> Options
    ) {
        self.init(
            title: title,
            icon: Image(systemName: systemImage),
            hasExportFolder: hasExportFolder,
            sectionTitle: sectionTitle,
            arrowEdge: arrowEdge,
            action: action,
            options: options
        )
    }
}
