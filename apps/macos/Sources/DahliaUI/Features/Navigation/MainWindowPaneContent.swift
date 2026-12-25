import SwiftUI

/// 通常画面を保持したまま、同じ split view pane 内で設定内容へ切り替える。
package struct MainWindowPaneContent<MainContent: View, SettingsContent: View>: View {
    package enum SettingsBackground {
        case detail
        case sidebar
    }

    package let isShowingSettings: Bool
    package var settingsBackground = SettingsBackground.detail
    @ViewBuilder let mainContent: MainContent
    @ViewBuilder let settingsContent: SettingsContent

    package var body: some View {
        ZStack {
            mainContent
                .allowsHitTesting(!isShowingSettings)
                .disabled(isShowingSettings)
                .accessibilityHidden(isShowingSettings)

            if isShowingSettings {
                settingsContent
                    .background {
                        settingsBackgroundView
                    }
            }
        }
    }

    @ViewBuilder
    private var settingsBackgroundView: some View {
        switch settingsBackground {
        case .detail:
            Rectangle().fill(.dahliaWindowBackground)
                .ignoresSafeArea()
        case .sidebar:
            Rectangle().fill(.dahliaWindowBackground)
                .overlay {
                    SidebarMaterialBackground()
                        .overlay {
                            Rectangle().fill(.dahliaWindowBackground)
                                .opacity(MainSidebarLayout.tintOpacity)
                        }
                }
                .ignoresSafeArea()
        }
    }

    package init(
        isShowingSettings: Bool,
        settingsBackground: SettingsBackground = SettingsBackground.detail,
        @ViewBuilder mainContent: () -> MainContent,
        @ViewBuilder settingsContent: () -> SettingsContent
    ) {
        self.isShowingSettings = isShowingSettings
        self.settingsBackground = settingsBackground
        self.mainContent = mainContent()
        self.settingsContent = settingsContent()
    }
}
