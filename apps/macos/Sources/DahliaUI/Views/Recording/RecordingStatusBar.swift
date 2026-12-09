import AppKit
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct RecordingStatusBar: View {
    @Bindable var viewModel: RecordingStore
    package var sidebarViewModel: SidebarViewModel
    package let recordingCoordinator: MeetingLaunchCoordinator

    @Preference(UIPreferenceKeys.liveSubtitleOverlayEnabled) private var liveSubtitleOverlayEnabled = false
    @State private var retainedRecordingMeetingItem: MeetingSidebarItem?

    private var recordingMeetingId: UUID? { viewModel.recordingMeetingId }

    private var currentRecordingMeetingItem: MeetingSidebarItem? {
        guard let recordingMeetingId else { return nil }
        return sidebarViewModel.meetingSidebarItem(id: recordingMeetingId)
    }

    private var recordingMeetingItem: MeetingSidebarItem? {
        currentRecordingMeetingItem
            ?? retainedRecordingMeetingItem.flatMap { $0.meetingId == recordingMeetingId ? $0 : nil }
    }

    private var recordingTitle: String {
        let title = recordingMeetingItem?.meetingName ?? ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.newMeeting : trimmed
    }

    private var activeRecordingSession: RecordingSessionTimeline? {
        let sessions = viewModel.activeTranscriptStore.recordingSessions
        return sessions.last(where: { $0.endedAt == nil }) ?? sessions.last
    }

    private var recordingTimelineStart: Date {
        activeRecordingSession?.startedAt
            ?? viewModel.activeTranscriptStore.recordingStartTime
            ?? recordingMeetingItem?.effectiveRecordingStartedAt
            ?? Date.now
    }

    private var transcriptionMode: TranscriptionMode {
        viewModel.activeTranscriptionMode ?? .defaultMode
    }

    private var recordingLabels: (activity: String, returnToMeeting: String, stop: String) {
        switch transcriptionMode {
        case .realtime:
            (L10n.transcribingNow, L10n.returnToTranscribingMeeting, L10n.stopTranscribing)
        case .batch:
            (L10n.recordingNow, L10n.returnToRecordingMeeting, L10n.stopRecording)
        }
    }

    package var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button(action: returnToRecordingMeeting) {
                    panelContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(recordingMeetingId == nil)
                .accessibilityLabel("\(recordingLabels.activity), \(recordingTitle)")

                Button(recordingLabels.stop, systemImage: "stop.fill", action: recordingCoordinator.stopRecording)
                    .labelStyle(.iconOnly)
                    .dahliaFixedSymbol()
                    .buttonStyle(.dahlia(.destructive))
                    .controlSize(.small)
            }

            Divider()

            VStack(spacing: 6) {
                microphoneMenu
                systemAudioMenu
                screenSourceMenu
            }

            Divider()

            RecordingLiveSection(
                viewModel: viewModel,
                sidebarViewModel: sidebarViewModel,
                subtitlesEnabled: $liveSubtitleOverlayEnabled,
                languageMenu: languageMenu
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 0.5)
        }
        .onAppear(perform: retainCurrentRecordingMeetingItem)
        .onChange(of: currentRecordingMeetingItem) {
            retainCurrentRecordingMeetingItem()
        }
        .onChange(of: recordingMeetingId) {
            guard recordingMeetingId != nil else {
                retainedRecordingMeetingItem = nil
                return
            }
            retainCurrentRecordingMeetingItem()
        }
    }

    private var panelContent: some View {
        HStack(spacing: 8) {
            RecordingActivityIcon(mode: transcriptionMode)

            VStack(alignment: .leading, spacing: 2) {
                Text(recordingLabels.activity)
                    .font(.dahliaSecondary.bold())
                    .foregroundStyle(.red)

                Text(recordingTitle)
                    .font(.dahliaSecondary)
                    .foregroundStyle(DahliaDesign.primaryTextColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            elapsedText
                .fixedSize()
        }
    }

    private var elapsedText: some View {
        TimelineView(.periodic(from: recordingTimelineStart, by: 1)) { context in
            Text(formatElapsedTime(at: context.date))
                .font(.dahliaSecondary.monospaced())
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .lineLimit(1)
        }
    }

    private var microphoneMenu: some View {
        RecordingSourceMenu(
            title: L10n.mic,
            displayValue: selectedMicrophoneDisplayName,
            systemImage: "mic.fill",
            audioLevelStore: viewModel.recordingAudioLevelStore,
            inputSource: .microphone,
            isInputActive: viewModel.isRecordingAudioSourceActive(.microphone),
            selection: $viewModel.microphoneSelection,
            items: microphoneMenuItems
        ) { oldValue, newValue in
            viewModel.handleMicrophoneSelectionChange(from: oldValue, to: newValue)
        }
        .overlay {
            if let deviceID = viewModel.selectedBuiltInMicrophoneID {
                HStack(spacing: 6) {
                    Color.clear
                        .frame(width: 14)
                        .allowsHitTesting(false)

                    Text(L10n.mic)
                        .font(.dahliaSecondary.weight(.semibold))
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)

                    MicrophoneInputVolumeControl(viewModel: viewModel, deviceID: deviceID)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
            }
        }
        .task {
            await viewModel.refreshAvailableMicrophones()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task {
                await viewModel.refreshAvailableMicrophones()
            }
        }
    }

    private var microphoneMenuItems: [RecordingSourceMenuItem<MicrophoneSelection>] {
        var items: [RecordingSourceMenuItem<MicrophoneSelection>] = [
            .option(title: L10n.none, value: .none),
            .divider,
            .option(title: viewModel.systemDefaultMicrophoneTitle, value: .systemDefault),
        ]

        if !viewModel.availableMicrophones.isEmpty {
            items.append(.divider)
            items.append(contentsOf: viewModel.availableMicrophones.map { microphone in
                .option(title: microphone.name, value: .device(microphone.id))
            })
        }

        return items
    }

    private var systemAudioMenu: some View {
        RecordingSourceMenu(
            title: L10n.system,
            displayValue: viewModel.isSystemAudioEnabled ? L10n.record : L10n.none,
            systemImage: "speaker.wave.2.fill",
            audioLevelStore: viewModel.recordingAudioLevelStore,
            inputSource: .system,
            isInputActive: viewModel.isRecordingAudioSourceActive(.system),
            selection: $viewModel.isSystemAudioEnabled,
            items: [
                .option(title: L10n.noComputerAudio, value: false),
                .option(title: L10n.recordComputerAudio, value: true),
            ]
        ) { oldValue, newValue in
            viewModel.handleSystemAudioSelectionChange(from: oldValue, to: newValue)
        }
    }

    private var screenSourceMenu: some View {
        RecordingSourceMenu(
            title: L10n.screen,
            displayValue: selectedScreenSourceDisplayName,
            systemImage: "rectangle.on.rectangle",
            help: L10n.screenSourceHelp,
            selection: Binding(
                get: { viewModel.screenshotCapture.screenshotCaptureSource },
                set: { viewModel.screenshotCapture.selectScreenshotSource($0) }
            ),
            items: screenSourceMenuItems
        )
        .onAppear {
            viewModel.screenshotCapture.refreshAvailableWindows()
        }
        .onHover { hovering in
            if hovering {
                viewModel.screenshotCapture.refreshAvailableWindows()
            }
        }
    }

    private var screenSourceMenuItems: [RecordingSourceMenuItem<ScreenshotCaptureSource>] {
        var items: [RecordingSourceMenuItem<ScreenshotCaptureSource>] = [
            .option(title: L10n.notSelected, value: .none),
            .divider,
            .option(title: L10n.entireDesktop, value: .entireDesktop),
            .divider,
        ]
        items.append(contentsOf: viewModel.screenshotCapture.availableWindows.map { window in
            .option(title: window.displayName, value: .window(window.id))
        })
        return items
    }

    private var selectedMicrophoneDisplayName: String {
        switch viewModel.microphoneSelection {
        case .none:
            L10n.none
        case .systemDefault:
            viewModel.systemDefaultMicrophoneTitle
        case let .device(id):
            viewModel.availableMicrophones.first(where: { $0.id == id })?.name ?? viewModel.systemDefaultMicrophoneTitle
        }
    }

    private var languageMenu: some View {
        RecordingSourceMenu(
            title: L10n.spokenLanguage,
            displayValue: languageName(displayedLiveSubtitleLocale),
            systemImage: "globe",
            help: L10n.spokenLanguageHelp,
            selection: Binding(
                get: { displayedLiveSubtitleLocale },
                set: { viewModel.selectLiveSubtitleLocale($0) }
            ),
            items: liveSubtitleLocales.map { .option(title: languageName($0.identifier), value: $0.identifier) }
        )
    }

    private func languageName(_ identifier: String) -> String {
        Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier
    }

    private var displayedLiveSubtitleLocale: String {
        viewModel.liveRecognitionLocaleIdentifier
    }

    private var liveSubtitleLocales: [Locale] {
        if viewModel.filteredLocales.isEmpty {
            [Locale(identifier: displayedLiveSubtitleLocale)]
        } else {
            viewModel.filteredLocales
        }
    }

    private var selectedScreenSourceDisplayName: String {
        switch viewModel.screenshotCapture.screenshotCaptureSource {
        case .none:
            L10n.notSelected
        case .entireDesktop:
            L10n.entireDesktop
        case let .window(windowID):
            viewModel.screenshotCapture.availableWindows.first(where: { $0.id == windowID })?.displayName ?? L10n.notSelected
        }
    }

    private func returnToRecordingMeeting() {
        guard let recordingMeetingId else { return }
        sidebarViewModel.selectMeeting(recordingMeetingId)
        viewModel.details.returnToRecordingMeeting()
    }

    private func retainCurrentRecordingMeetingItem() {
        if let currentRecordingMeetingItem {
            retainedRecordingMeetingItem = currentRecordingMeetingItem
        } else if retainedRecordingMeetingItem?.meetingId != recordingMeetingId {
            retainedRecordingMeetingItem = nil
        }
    }

    private func formatElapsedTime(at date: Date) -> String {
        let elapsedSeconds = if let activeRecordingSession {
            activeRecordingSession.offsetSeconds + date.timeIntervalSince(activeRecordingSession.startedAt)
        } else {
            date.timeIntervalSince(recordingTimelineStart)
        }
        let totalSeconds = max(0, Int(elapsedSeconds.rounded(.down)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

private enum RecordingSourceMenuItem<Value: Hashable> {
    case option(title: String, value: Value)
    case divider
}

private struct RecordingSourceMenu<Value: Hashable>: View {
    package let title: String
    package let displayValue: String
    package let systemImage: String
    package var help: String?
    package var audioLevelStore: RecordingAudioLevelStore?
    package var inputSource: RecordingAudioSource?
    package var isInputActive = false
    @Binding var selection: Value
    package let items: [RecordingSourceMenuItem<Value>]
    package var onSelectionChange: (Value, Value) -> Void = { _, _ in }

    package var body: some View {
        RecordingSourceControlLabel(
            title: title,
            value: displayValue,
            systemImage: systemImage,
            help: help,
            audioLevelStore: audioLevelStore,
            inputSource: inputSource,
            isInputActive: isInputActive
        )
        .overlay {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: RecordingSourceControlLabel.leadingWidth)
                    .allowsHitTesting(false)

                RecordingSourcePopupButton(
                    selection: $selection,
                    items: items,
                    onSelectionChange: onSelectionChange
                )
                .frame(maxWidth: .infinity, minHeight: 32)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("\(title), \(displayValue)")
    }

}

private struct RecordingSourcePopupButton<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    package let items: [RecordingSourceMenuItem<Value>]
    package let onSelectionChange: (Value, Value) -> Void

    private var options: [(title: String, value: Value)] {
        items.compactMap { item in
            if case let .option(title, value) = item {
                return (title, value)
            }
            return nil
        }
    }

    package func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    package func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.alphaValue = 0.01
        button.autoenablesItems = false
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionDidChange(_:))
        return button
    }

    package func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = items.map { item -> String? in
            if case let .option(title, _) = item { title } else { nil }
        }
        if context.coordinator.renderedTitles != titles {
            context.coordinator.renderedTitles = titles
            button.removeAllItems()

            var optionIndex = 0
            for title in titles {
                if let title {
                    // addItem(withTitle:) は同名の既存項目を除去してしまうため、
                    // 同名ウィンドウ・同名マイクが共存できるよう NSMenuItem を直接追加する。
                    let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    menuItem.tag = optionIndex
                    button.menu?.addItem(menuItem)
                    optionIndex += 1
                } else {
                    button.menu?.addItem(.separator())
                }
            }
        }

        if let selectedIndex = options.firstIndex(where: { $0.value == selection }) {
            button.selectItem(withTag: selectedIndex)
        }
    }

    package final class Coordinator: NSObject {
        package var parent: RecordingSourcePopupButton
        package var renderedTitles: [String?]?

        package init(parent: RecordingSourcePopupButton) {
            self.parent = parent
        }

        @MainActor @objc func selectionDidChange(_ sender: NSPopUpButton) {
            guard let selectedItem = sender.selectedItem,
                  selectedItem.tag >= 0,
                  selectedItem.tag < parent.options.count else { return }

            let newValue = parent.options[selectedItem.tag].value
            let oldValue = parent.selection
            parent.selection = newValue
            guard oldValue != newValue else { return }
            parent.onSelectionChange(oldValue, newValue)
        }
    }
}

private struct RecordingSourceControlLabel: View {
    /// The icon and title column, left free of the popup overlay so the info mark stays clickable.
    package static let leadingWidth: CGFloat = 8 + 14 + 6 + titleWidth + 6
    private static let titleWidth: CGFloat = 74

    package let title: String
    package let value: String
    package let systemImage: String
    package let help: String?
    package let audioLevelStore: RecordingAudioLevelStore?
    package let inputSource: RecordingAudioSource?
    package let isInputActive: Bool

    package var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.dahliaSecondary)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .frame(width: 14)

            HStack(spacing: 3) {
                Text(title)
                    .font(.dahliaSecondary.weight(.semibold))
                    .foregroundStyle(DahliaDesign.primaryTextColor)
                    .lineLimit(1)
                if let help {
                    SettingsInfoButton(help: help)
                        .font(.dahliaSecondary)
                }
            }
            .frame(width: Self.titleWidth, alignment: .leading)

            Text(value)
                .font(.dahliaSecondary)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let audioLevelStore, let inputSource {
                RecordingInputLevelMeter(
                    store: audioLevelStore,
                    source: inputSource,
                    isActive: isInputActive
                )
            }

            Image(systemName: "chevron.down")
                .font(.dahliaSecondary.weight(.semibold))
                .foregroundStyle(DahliaDesign.optionalTextColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DahliaDesign.Highlight.regularCornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .contentShape(RoundedRectangle(
            cornerRadius: DahliaDesign.Highlight.regularCornerRadius,
            style: .continuous
        ))
    }

}

private struct RecordingInputLevelMeter: View {
    private static let segmentHeights: [CGFloat] = [4, 6, 8, 10, 12]

    @Bindable var store: RecordingAudioLevelStore
    package let source: RecordingAudioSource
    package let isActive: Bool

    private var level: Double {
        store.level(for: source)
    }

    private var activeSegmentCount: Int {
        guard isActive, level > 0 else { return 0 }
        return min(Self.segmentHeights.count, max(1, Int(ceil(level * Double(Self.segmentHeights.count)))))
    }

    package var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Self.segmentHeights.enumerated(), id: \.offset) { index, height in
                Capsule()
                    .fill(index < activeSegmentCount ? Color.green : Color.secondary.opacity(0.2))
                    .frame(width: 3, height: height)
            }
        }
        .frame(width: 23, height: 12, alignment: .bottom)
        .opacity(isActive ? 1 : 0.45)
        .accessibilityLabel(L10n.inputLevel)
        .accessibilityValue(Text(level, format: .percent.precision(.fractionLength(0))))
    }
}
