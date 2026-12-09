import DahliaFoundation
import SwiftUI

package struct MainSidebarAccountLanguageMenuView: View {
    package var navigation: MainSidebarAccountMenuNavigationState

    package let onSelectLanguage: () -> Void

    @Environment(AppSettings.self) private var settings

    package var body: some View {
        VStack(spacing: 2) {
            ForEach(AppLanguage.allCases.enumerated(), id: \.element.id) { index, language in
                MainSidebarAccountMenuRow(
                    title: language.displayName,
                    selectionState: language == settings.appLanguage,
                    isEnabled: language != settings.appLanguage,
                    isKeyboardHighlighted: navigation.activeMenu == .languages && navigation.submenuSelection == index,
                    showsHelp: false,
                    onHoverStart: { navigation.selectSubmenu(index) },
                    action: { select(language) }
                )
            }
        }
    }

    private func select(_ language: AppLanguage) {
        settings.appLanguage = language
        onSelectLanguage()
    }

}
