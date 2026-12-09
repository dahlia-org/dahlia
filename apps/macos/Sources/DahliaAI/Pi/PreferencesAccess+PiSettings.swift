import DahliaDomain
import DahliaFoundation
import Foundation

package extension PreferencesAccess {
    var piFileAccessSettings: PiFileAccessSettings {
        get { PiFileAccessSettings.load(defaults: self) }
        set { newValue.save(defaults: self) }
    }

    var piWorkingDirectoryPath: String {
        value(for: PreferenceKey<String>(PiWorkingDirectory.defaultsKey()), default: "")
            .trimmingCharacters(in: .whitespaces).nilIfBlank ?? PiWorkingDirectory.defaultPath
    }
}
