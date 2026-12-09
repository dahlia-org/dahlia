import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct MenuBarRecordingControls: View {
    @Environment(MainWindowOpener.self) private var windowOpener
    package let state: MenuBarRecordingState
    package let recordingCoordinator: MeetingLaunchCoordinator

    @Environment(AppSettings.self) private var settings
    @Preference(UIPreferenceKeys.liveSubtitleOverlayEnabled) private var liveSubtitleOverlayEnabled = false

    package var body: some View {
        VStack {
            Button(action: toggleRecording) {
                Label(
                    state.isListening ? L10n.menuBarStopRecording : L10n.menuBarStartRecording,
                    systemImage: state.isListening ? "stop.fill" : "record.circle"
                )
            }
            .disabled(
                !state.isListening
                    && (!state.canBeginRecording || !recordingCoordinator.canStartNewMeeting)
                    && settings.currentWorkspace != nil
            )

            Toggle(isOn: $liveSubtitleOverlayEnabled) {
                Label(L10n.menuBarShowLiveSubtitles, systemImage: "text.bubble")
            }
            recordingSettingsMenus
        }
        .onAppear {
            state.refreshAvailableWindows()
        }
        .task {
            await state.refreshAvailableMicrophones()
        }
    }

    @ViewBuilder
    private var recordingSettingsMenus: some View {
        Menu {
            Button {
                state.selectMicrophone(.none)
            } label: {
                selectionLabel(L10n.none, isSelected: state.microphoneSelection == .none)
            }
            Divider()
            Button {
                state.selectMicrophone(.systemDefault)
            } label: {
                selectionLabel(
                    state.systemDefaultMicrophoneTitle,
                    isSelected: state.microphoneSelection == .systemDefault
                )
            }

            if !state.availableMicrophones.isEmpty {
                Divider()
            }

            ForEach(state.availableMicrophones) { microphone in
                Button {
                    state.selectMicrophone(.device(microphone.id))
                } label: {
                    selectionLabel(
                        microphone.name,
                        isSelected: state.microphoneSelection == .device(microphone.id)
                    )
                }
            }
        } label: {
            Label(L10n.microphone, systemImage: "mic.fill")
        }

        Menu {
            Button {
                state.setSystemAudioEnabled(false)
            } label: {
                selectionLabel(L10n.noComputerAudio, isSelected: !state.isSystemAudioEnabled)
            }
            Button {
                state.setSystemAudioEnabled(true)
            } label: {
                selectionLabel(L10n.recordComputerAudio, isSelected: state.isSystemAudioEnabled)
            }
        } label: {
            Label(L10n.systemAudio, systemImage: "speaker.wave.2.fill")
        }

        Menu {
            if state.filteredLocales.isEmpty {
                let identifier = displayedLiveSubtitleLocale
                let name = Locale.current.localizedString(forIdentifier: identifier) ?? identifier
                Button {
                    state.selectLiveSubtitleLocale(identifier)
                } label: {
                    selectionLabel(name, isSelected: true)
                }
            } else {
                ForEach(state.filteredLocales, id: \.identifier) { locale in
                    let identifier = locale.identifier
                    let name = locale.localizedString(forIdentifier: identifier) ?? identifier
                    Button {
                        state.selectLiveSubtitleLocale(identifier)
                    } label: {
                        selectionLabel(name, isSelected: displayedLiveSubtitleLocale == identifier)
                    }
                }
            }
        } label: {
            Label(L10n.liveTranscriptionLanguage, systemImage: "globe")
        }

        Menu {
            Button {
                state.selectScreenshotSource(.none)
            } label: {
                selectionLabel(L10n.notSelected, isSelected: state.screenshotCaptureSource == .none)
            }
            Divider()
            Button {
                state.selectScreenshotSource(.entireDesktop)
            } label: {
                selectionLabel(
                    L10n.entireDesktop,
                    isSelected: state.screenshotCaptureSource == .entireDesktop
                )
            }

            if !state.availableWindows.isEmpty {
                Divider()
            }

            ForEach(state.availableWindows) { window in
                Button {
                    state.selectScreenshotSource(.window(window.id))
                } label: {
                    selectionLabel(
                        window.displayName,
                        isSelected: state.screenshotCaptureSource == .window(window.id)
                    )
                }
            }
        } label: {
            Label(L10n.source, systemImage: "rectangle.on.rectangle")
        }
    }

    private var effectiveTranscriptionMode: TranscriptionMode {
        if state.isListening {
            state.activeTranscriptionMode ?? .batch
        } else {
            .batch
        }
    }

    private var displayedLiveSubtitleLocale: String {
        if state.isListening {
            state.liveRecognitionLocaleIdentifier
        } else {
            effectiveTranscriptionMode == .realtime ? state.transcriptionLocale : state.liveSubtitleLocale
        }
    }

    private func selectionLabel(_ title: String, isSelected: Bool) -> some View {
        Group {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggleRecording() {
        if state.isListening {
            recordingCoordinator.stopRecording()
        } else if settings.currentWorkspace == nil {
            windowOpener.openMainWindow()
        } else {
            recordingCoordinator.startQuickRecording()
        }
    }
}
