import DahliaDomain
import DahliaFoundation
import SwiftUI

/// データ処理フローで選択する、自動スクリーンショット取得の設定。
package struct ScreenshotSettingsView: View {
    @Environment(AppSettings.self) private var settings

    package var body: some View {
        Section {
            Toggle(isOn: Bindable(settings).automaticScreenshotAdaptiveIntervalEnabled) {
                Text(L10n.adaptiveScreenshotInterval)
                Text(L10n.adaptiveScreenshotIntervalDescription)
            }
            .toggleStyle(.dahliaSwitch)

            Picker(selection: Bindable(settings).automaticScreenshotIntervalSeconds) {
                ForEach(AppPreferences.automaticScreenshotIntervalOptions, id: \.self) { interval in
                    Text(L10n.seconds(interval)).font(.dahliaBody).tag(interval)
                }
            } label: {
                Text(L10n.screenshotInterval)
                Text(settings.automaticScreenshotAdaptiveIntervalEnabled
                    ? L10n.adaptiveScreenshotIntervalFallbackDescription
                    : L10n.fixedScreenshotIntervalDescription)
            }
            .pickerStyle(.menu)

            Picker(selection: Bindable(settings).automaticScreenshotChangeThresholdPercent) {
                ForEach(AppPreferences.automaticScreenshotChangeThresholdPercentOptions, id: \.self) { threshold in
                    Text(L10n.percent(threshold)).font(.dahliaBody).tag(threshold)
                }
            } label: {
                Text(L10n.screenshotChangeThreshold)
                Text(settings.automaticScreenshotAdaptiveIntervalEnabled
                    ? L10n.adaptiveScreenshotChangeThresholdDescription
                    : L10n.fixedScreenshotChangeThresholdDescription)
            }
            .pickerStyle(.menu)

            Toggle(isOn: Bindable(settings).automaticScreenshotSelectsMeetingWindow) {
                Text(L10n.selectMeetingWindowForScreenshots)
                Text(L10n.selectMeetingWindowForScreenshotsDescription)
            }
            .toggleStyle(.dahliaSwitch)
        } header: {
            Text(L10n.automaticScreenshots)
                .font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.automaticScreenshotsDescription)
        }

        Section {
            Toggle(isOn: Bindable(settings).automaticScreenshotDetectChangesInSharedRegionOnly) {
                Text(L10n.detectScreenshotChangesInSharedContentOnly)
                Text(L10n.sharedContentChangeDetectionDescription)
            }
            .toggleStyle(.dahliaSwitch)

            Toggle(isOn: Bindable(settings).automaticScreenshotCropToSharedRegion) {
                Text(L10n.saveSharedContentOnly)
                Text(L10n.saveSharedContentOnlyDescription)
            }
            .toggleStyle(.dahliaSwitch)
        } header: {
            Text(L10n.sharedContent)
                .font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.sharedContentDetectionFallbackDescription)
        }
    }
}
