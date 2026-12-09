import SwiftUI

package struct PermissionSetupStepView: View {
    package static let permissions: [AppPermission] = [.screenAndSystemAudio, .microphone]

    package var body: some View {
        PermissionSettingsView(
            permissions: Self.permissions,
            showsDescription: false,
            showsPermissionFooters: false,
            prominentLabels: true
        )
        .frame(height: 390)
    }
}
