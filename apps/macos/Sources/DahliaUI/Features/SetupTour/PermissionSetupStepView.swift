import SwiftUI

package struct PermissionSetupStepView: View {
    package static let permissions: [AppPermission] = [.systemAudio, .microphone, .screenRecording]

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
