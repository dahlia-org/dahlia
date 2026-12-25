import DahliaDomain
import DahliaFoundation
import SwiftUI

/// App appearance, language, sidebar, and menu bar presentation. Calendar sources and event filters are in `CalendarSettingsView`.
package struct AppearanceSettingsView: View {
    package typealias Tab = AppearanceSettingsTab

    @Environment(AppSettings.self) private var settings
    @Preference(UIPreferenceKeys.meetingSidebarRowStyle)
    private var meetingSidebarRowStyle = MeetingSidebarRowStyle.standard.rawValue
    @Preference(UIPreferenceKeys.interfaceTextSize) private var textSize = Int(DahliaTypography.defaultBaseSize)
    @Preference(UIPreferenceKeys.chatContentWidth) private var chatContentWidth = ContentWidth.chatDefault
    @Preference(UIPreferenceKeys.mainContentWidth) private var mainContentWidth = ContentWidth.mainDefault
    @Environment(MainWindowNavigation.self) private var navigation

    package var body: some View {
        @Bindable var navigation = navigation
        VStack(spacing: 0) {
            // In a grouped form's header, the tabs share the column of the settings title and the sections below.
            Form {
                Section {
                    EmptyView()
                } header: {
                    UnderlineTabBar(tabs: Tab.allCases, selection: $navigation.appearanceTab, label: \.label, accessibilityLabel: L10n.appearance)
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)
            .fixedSize(horizontal: false, vertical: true)

            Form {
                switch navigation.appearanceTab {
                case .general: generalSection
                case .menuBar: menuBarCalendarSection
                }
            }
            .formStyle(.grouped)
            .font(.dahliaBody)
        }
        .onAppear {
            meetingSidebarRowStyle = MeetingSidebarRowStyle.resolved(rawValue: meetingSidebarRowStyle).rawValue
        }
    }

    @ViewBuilder
    private var generalSection: some View {
        Section {
            AppearanceSelectionView(selection: Bindable(settings).appAppearance)
        } header: {
            Text(L10n.appearance).font(.dahliaSectionHeader)
        }
        Section {
            ColorThemeSelectionView(selection: Bindable(settings).appColorTheme)
        } header: {
            Text(L10n.colorTheme).font(.dahliaSectionHeader)
        }
        Section {
            DahliaMenuPicker(
                title: L10n.appLanguage,
                selection: Bindable(settings).appLanguage,
                options: AppLanguage.allCases,
                label: \.displayName
            )
            DahliaMenuPicker(
                title: L10n.textSize,
                description: L10n.textSizeDescription,
                selection: $textSize,
                options: DahliaTypography.baseSizeOptions
            ) { $0 == Int(DahliaTypography.defaultBaseSize) ? L10n.defaultTextSize($0) : L10n.textSizePoints($0) }
            DahliaMenuPicker(
                title: L10n.chatContentWidth,
                description: L10n.chatContentWidthDescription,
                selection: $chatContentWidth,
                options: ContentWidth.allCases
            ) { $0.label(default: ContentWidth.chatDefault) }
            DahliaMenuPicker(
                title: L10n.mainContentWidth,
                description: L10n.mainContentWidthDescription,
                selection: $mainContentWidth,
                options: ContentWidth.allCases
            ) { $0.label(default: ContentWidth.mainDefault) }
            DahliaSegmentedPicker(
                title: L10n.sidebarDisplayStyle,
                selection: $meetingSidebarRowStyle,
                options: MeetingSidebarRowStyle.allCases.map(\.rawValue)
            ) { MeetingSidebarRowStyle.resolved(rawValue: $0).label }
        } footer: {
            Text(L10n.textSizeFooter)
        }
    }

    private var menuBarCalendarSection: some View {
        Section {
            Toggle(isOn: Bindable(settings).menuBarCalendarEnabled) {
                Text(L10n.menuBarCalendarDisplay)
                Text(L10n.menuBarCalendarDisplayDescription)
            }
            .toggleStyle(.dahliaSwitch)

            Toggle(isOn: Bindable(settings).menuBarCalendarShowsEventTitle) {
                Text(L10n.menuBarCalendarEventTitle)
                Text(L10n.menuBarCalendarEventTitleDescription)
            }
            .toggleStyle(.dahliaSwitch)
            .disabled(!settings.menuBarCalendarEnabled)

            Toggle(isOn: Bindable(settings).menuBarCalendarShowsCountdown) {
                Text(L10n.menuBarCalendarCountdown)
                Text(L10n.menuBarCalendarCountdownDescription)
            }
            .toggleStyle(.dahliaSwitch)
            .disabled(!settings.menuBarCalendarEnabled)
        } header: {
            Text(L10n.menuBarCalendar)
                .font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.menuBarCalendarDescription)
        }
    }
}
