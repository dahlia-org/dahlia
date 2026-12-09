import DahliaDomain
import DahliaFoundation
import Foundation

package extension PreferencesAccess {
    var piFileAccessSettings: PiFileAccessSettings {
        get { withDefaults { PiFileAccessSettings.load(defaults: $0) } }
        set { withDefaults { newValue.save(defaults: $0) } }
    }

    var piWorkingDirectoryPath: String {
        value(for: PreferenceKey<String>(PiWorkingDirectory.defaultsKey()), default: "")
            .trimmingCharacters(in: .whitespaces).nilIfBlank ?? PiWorkingDirectory.defaultPath
    }
}
