import Observation

@MainActor
@Observable
package final class PermissionGuideModel {
    package private(set) var statuses: [AppPermission: AppPermissionStatus]
    package private(set) var requestingPermission: AppPermission?
    package var settingsOpenFailed = false

    var guidedPermission: AppPermission?
    var visibleGuide: AppPermission?

    private var refreshGeneration = 0
    private var polledDuringRefresh: Set<AppPermission> = []
    private let provider: any AppPermissionProviding
    private let settingsOpener: any SystemSettingsOpening

    package init(
        provider: any AppPermissionProviding = SystemAppPermissionProvider(),
        settingsOpener: any SystemSettingsOpening = SystemSettingsOpener()
    ) {
        self.provider = provider
        self.settingsOpener = settingsOpener
        statuses = Dictionary(uniqueKeysWithValues: AppPermission.allCases.map { ($0, AppPermissionStatus.requiresReview) })
    }

    package func status(for permission: AppPermission) -> AppPermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    package func refresh() async {
        guard requestingPermission == nil else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        polledDuringRefresh.removeAll()
        let permissions = AppPermission.allCases.filter { $0 != .systemAudio } + [.systemAudio]
        for permission in permissions {
            let status = await provider.status(for: permission)
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            if !polledDuringRefresh.contains(permission) { statuses[permission] = status }
        }
    }

    package func performPrimaryAction(for permission: AppPermission) async {
        guard requestingPermission == nil else { return }
        guard !permission.opensSystemSettingsDirectly,
              [.notDetermined, .requiresReview].contains(status(for: permission)) else {
            openSystemSettings(for: permission)
            return
        }

        refreshGeneration += 1
        requestingPermission = permission
        statuses[permission] = await provider.request(permission)
        requestingPermission = nil
        // The screen capture prompt can open System Settings itself.
        if permission == .screenRecording, status(for: permission) == .denied {
            guidedPermission = permission
        }
        await refresh()
    }

    package func openSystemSettings(for permission: AppPermission) {
        settingsOpenFailed = !settingsOpener.openSettings(for: permission)
        guidedPermission = settingsOpenFailed || [.granted, .restricted].contains(status(for: permission)) ? nil : permission
    }

    enum GuideAction {
        case wait, dismiss, returnToDahlia
    }

    func checkGuide(_ permission: AppPermission) async -> GuideAction {
        let generation = refreshGeneration
        let status = await provider.status(for: permission)
        guard !Task.isCancelled, guidedPermission == permission, generation == refreshGeneration else { return .dismiss }
        polledDuringRefresh.insert(permission)
        let previous = self.status(for: permission)
        statuses[permission] = status
        if status == .restricted { return .dismiss }
        guard status == .granted else { return .wait }
        return previous == .denied || previous == .notDetermined ? .returnToDahlia : .dismiss
    }
}
