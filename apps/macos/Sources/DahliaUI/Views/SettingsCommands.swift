import DahliaFoundation
import SwiftUI

package struct SettingsCommands: Commands {
    package init(mainWindowNavigation: MainWindowNavigation?) { self.mainWindowNavigation = mainWindowNavigation }

    package let mainWindowNavigation: MainWindowNavigation?

    package var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(L10n.settingsMenuItem) {
                mainWindowNavigation?.openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            .disabled(mainWindowNavigation == nil)
        }
    }

}
