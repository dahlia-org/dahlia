import DahliaDomain
import DahliaFoundation

package enum UIPreferenceKeys {
    package static let interfaceTextSize = PreferenceKey<Int>(DahliaTypography.baseSizeUserDefaultsKey)
    package static let colorTheme = PreferenceKey<AppColorTheme>(AppColorTheme.userDefaultsKey)
    package static let mainContentWidth = PreferenceKey<ContentWidth>(ContentWidth.mainUserDefaultsKey)
    package static let chatContentWidth = PreferenceKey<ContentWidth>(ContentWidth.chatUserDefaultsKey)
    package static let meetingSidebarRowStyle = PreferenceKey<String>(AppPreferences.meetingSidebarRowStyleUserDefaultsKey)
    package static let chatDeliveryMode = PreferenceKey<ChatDeliveryMode>(AppPreferences.chatDeliveryModeUserDefaultsKey)
    package static let chatContinueAfterRestart = PreferenceKey<Bool>(AppPreferences.chatContinueAfterRestartUserDefaultsKey)
    package static let liveSubtitleOverlayEnabled = PreferenceKey<Bool>("liveSubtitleOverlayEnabled")
    package static let liveCanvasEnabled = PreferenceKey<Bool>("liveCanvasEnabled")
    package static let screenshotMinimumWidth = PreferenceKey<Double>("screenshotMinimumWidth")
}
