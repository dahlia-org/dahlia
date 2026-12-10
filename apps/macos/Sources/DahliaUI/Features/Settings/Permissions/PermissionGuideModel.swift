import Observation

@MainActor
@Observable
package final class PermissionGuideModel {
    package private(set) var statuses: [AppPermission: AppPermissionStatus]
    package private(set) var requestingPermission: AppPermission?
    package var settingsOpenFailed = false

    private let provider: any AppPermissionProviding
    private let settingsOpener: any SystemSettingsOpening

    package init(
        provider: any AppPermissionProviding = SystemAppPermissionProvider(),
        settingsOpener: any SystemSettingsOpening = SystemSettingsOpener()
    ) {
        self.provider = provider
        self.settingsOpener = settingsOpener
        statuses = Dictionary(uniqueKeysWithValues: AppPermission.allCases.map { ($0, provider.status(for: $0)) })
    }

    package func status(for permission: AppPermission) -> AppPermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    package func refresh() {
        for permission in AppPermission.allCases {
            statuses[permission] = provider.status(for: permission)
        }
    }

    package func performPrimaryAction(for permission: AppPermission) async {
        guard requestingPermission == nil else { return }
        guard !permission.opensSystemSettingsDirectly,
              [.notDetermined, .requiresReview].contains(status(for: permission)) else {
            openSystemSettings(for: permission)
            return
        }

        requestingPermission = permission
        statuses[permission] = await provider.request(permission)
        requestingPermission = nil
    }

    package func openSystemSettings(for permission: AppPermission) {
        settingsOpenFailed = !settingsOpener.openSettings(for: permission)
    }
}
