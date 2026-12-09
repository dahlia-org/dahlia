import DahliaFoundation
import SwiftUI

package struct WorkingLanguagesSetupStepView: View {
    package var body: some View {
        Form {
            Section {
                AppLanguageSelectionRow()
            } header: {
                Text(L10n.recognitionAndOCRLanguages)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.appLanguagesDescription)
            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: 640)
        .frame(height: 330)
    }
}
