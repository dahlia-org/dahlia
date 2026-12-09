import DahliaFoundation
import DahliaUI
import SwiftUI

struct AppSceneCommands: Commands {
    let bootstrap: AppBootstrap

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(L10n.createNewMeeting) { bootstrap.presentation?.createMeeting() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(bootstrap.presentation?.canCreateMeeting != true)
        }
        SettingsCommands(mainWindowNavigation: bootstrap.presentation?.mainWindowNavigation)
        CommandGroup(after: .appInfo) {
            if let presentation = bootstrap.presentation {
                CheckForUpdatesView(controller: presentation.navigation.updater)
            }
        }
    }
}
