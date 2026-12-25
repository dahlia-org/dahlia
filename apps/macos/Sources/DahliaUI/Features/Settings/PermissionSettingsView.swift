import DahliaFoundation
import SwiftUI

package struct PermissionSettingsView: View {
    @State private var guideSource: CGPoint?
    @State private var model: PermissionGuideModel
    private let permissions: [AppPermission]
    private let showsDescription: Bool
    private let showsPermissionFooters: Bool
    private let prominentLabels: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PreferencesStore.self) private var preferences

    @MainActor
    package init(
        permissions: [AppPermission] = AppPermission.allCases,
        showsDescription: Bool = true,
        showsPermissionFooters: Bool = true,
        prominentLabels: Bool = false,
        model: PermissionGuideModel = PermissionGuideModel()
    ) {
        self.permissions = permissions
        self.showsDescription = showsDescription
        self.showsPermissionFooters = showsPermissionFooters
        self.prominentLabels = prominentLabels
        _model = State(initialValue: model)
    }

    package var body: some View {
        Form {
            ForEach(permissions) { permission in
                Section {
                    PermissionSettingsRow(
                        permission: permission,
                        status: model.status(for: permission),
                        isRequesting: model.requestingPermission == permission,
                        actionsDisabled: model.requestingPermission != nil,
                        prominentLabel: prominentLabels,
                        showsHelp: showsPermissionFooters,
                        isLifted: model.visibleGuide == permission
                    ) { source in
                        guideSource = source
                        Task {
                            await model.performPrimaryAction(for: permission)
                        }
                    }
                } header: {
                    if showsDescription, permission == permissions.first {
                        Text(L10n.permissionGuideDescription)
                            .font(.dahliaBody)
                            .foregroundStyle(DahliaDesign.secondaryTextColor)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.refresh()
        }
        .task(id: model.guidedPermission) {
            guard let permission = model.guidedPermission else { return }
            await PermissionGuidePanel.present(permission, from: guideSource, preferences: preferences, model: model)
            if !Task.isCancelled { model.guidedPermission = nil }
        }
        .onDisappear { model.guidedPermission = nil }
        .alert(L10n.systemSettingsOpenFailed, isPresented: $model.settingsOpenFailed) {} message: {
            Text(L10n.systemSettingsOpenFailedDescription)
        }
    }
}

extension View {
    func permissionGuidePlaceholder(isLifted: Bool) -> some View {
        opacity(isLifted ? 0 : 1)
            .disabled(isLifted)
            .accessibilityHidden(isLifted)
            .overlay {
                if isLifted {
                    RoundedRectangle(cornerRadius: DahliaDesign.Card.compactCornerRadius)
                        .strokeBorder(DahliaDesign.primaryTextColor.opacity(0.34), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .overlay {
                            Text(L10n.permissionGuideCompleteInSettings)
                                .font(.dahliaHeadline)
                                .foregroundStyle(DahliaDesign.secondaryTextColor)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                        }
                }
            }
            .animation(.easeInOut(duration: 0.16), value: isLifted)
    }
}

private struct PermissionSettingsRow: View {
    let permission: AppPermission
    let status: AppPermissionStatus
    let isRequesting: Bool
    let actionsDisabled: Bool
    let prominentLabel: Bool
    let showsHelp: Bool
    let isLifted: Bool
    let action: (CGPoint?) -> Void
    @State private var rowFrame = CGRect.zero

    var body: some View {
        LabeledContent {
            actionButton
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(permission.title)
                            .font(prominentLabel ? .dahliaTitle2.bold() : .dahliaHeadline)
                        if showsHelp, !helpText.isEmpty {
                            SettingsInfoButton(help: helpText)
                        }
                    }
                    Text(permission.description)
                        .font(prominentLabel ? .dahliaBody : .dahliaSecondary)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                    Label(status.label, systemImage: status.systemImage)
                        .font(.dahliaSecondary)
                        .foregroundStyle(statusColor)
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: permission.systemImage)
                    .font(.dahliaTitle)
                    .dahliaFixedSymbol()
            }
        }
        .padding(.vertical, 6)
        .permissionGuidePlaceholder(isLifted: isLifted)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rowFrame = $0 }
    }

    private var helpText: String {
        [permission.guidance(for: status), permission.footer].compactMap(\.self).joined(separator: "\n\n")
    }

    private var actionButton: some View {
        Group {
            if isRequestable {
                baseButton
                    .buttonStyle(.dahlia(.primary))
            } else {
                baseButton
                    .buttonStyle(.dahlia())
            }
        }
        .disabled(actionsDisabled)
        .accessibilityLabel(accessibilityActionLabel)
        .accessibilityHint(permission.description)
    }

    private var baseButton: some View {
        Button {
            guard let window = NSApp.keyWindow, let content = window.contentView, !rowFrame.isEmpty else {
                action(nil)
                return
            }
            let center = CGPoint(x: rowFrame.midX, y: content.isFlipped ? rowFrame.midY : content.bounds.height - rowFrame.midY)
            action(window.convertPoint(toScreen: content.convert(center, to: nil)))
        } label: {
            actionButtonLabel
                .fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(prominentLabel ? .large : .regular)
    }

    @ViewBuilder
    private var actionButtonLabel: some View {
        if isRequesting {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel(actionLabel)
        } else {
            Text(actionLabel)
        }
    }

    private var actionLabel: String {
        if permission.opensSystemSettingsDirectly {
            return L10n.openSystemSettings
        }
        return switch status {
        case .notDetermined:
            L10n.allowAccess
        case .requiresReview:
            L10n.checkAccess
        case .granted, .denied, .restricted:
            L10n.openSystemSettings
        }
    }

    private var isRequestable: Bool {
        !permission.opensSystemSettingsDirectly
            && (status == .notDetermined || status == .requiresReview)
    }

    private var accessibilityActionLabel: Text {
        Text("\(permission.title), \(actionLabel)")
    }

    private var statusColor: Color {
        switch status {
        case .notDetermined, .requiresReview:
            .secondary
        case .granted:
            .green
        case .denied, .restricted:
            .orange
        }
    }
}
