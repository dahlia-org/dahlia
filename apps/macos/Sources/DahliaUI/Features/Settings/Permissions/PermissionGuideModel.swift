import Observation

@MainActor
@Observable
package final class PermissionGuideModel {
    package private(set) var statuses: [AppPermission: AppPermissionStatus]
    package private(set) var requestingPermission: AppPermission?
    package var settingsOpenFailed = false

    private var refreshGeneration = 0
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
        let permissions = AppPermission.allCases.filter { $0 != .systemAudio } + [.systemAudio]
        for permission in permissions {
            let status = await provider.status(for: permission)
            guard generation == refreshGeneration, !Task.isCancelled else { return }
            statuses[permission] = status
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
        await refresh()
    }

    package func openSystemSettings(for permission: AppPermission) {
        settingsOpenFailed = !settingsOpener.openSettings(for: permission)
    }
}
