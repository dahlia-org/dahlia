import DahliaDomain

@MainActor
package enum SettingsUIRouter {
    package static func open(_ entry: SettingsCatalogDomain, in navigation: MainWindowNavigation) {
        guard let page = entry.page else { return }
        navigation.openSettings(category: page)
        if page == .appearance { navigation.appearanceTab = entry.appearanceTab ?? .general }
        if let tab = entry.agentTab { navigation.agentSettingsTab = tab }
        if let step = entry.processingStep { navigation.meetingProcessingSelection = step }
    }
}
