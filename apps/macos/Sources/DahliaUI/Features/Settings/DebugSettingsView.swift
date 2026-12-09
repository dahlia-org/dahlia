import DahliaCapture
import DahliaFoundation
import SwiftUI

package struct DebugSettingsView: View {
    @Environment(\.audioProcessActivityMonitor) private var audioProcessMonitor
    @Environment(\.openWindow) private var openWindow
    @State private var isAudioProcessMonitorRunning = false

    package var body: some View {
        Form {
            Section {
                Button(
                    isAudioProcessMonitorRunning ? L10n.stopAudioProcessActivityMonitor : L10n.startAudioProcessActivityMonitor,
                    systemImage: isAudioProcessMonitorRunning ? "stop.circle" : "waveform.badge.magnifyingglass",
                    action: toggleAudioProcessActivityMonitor
                )
                .disabled(audioProcessMonitor == nil)
            } header: {
                Text(L10n.audioProcessActivityMonitor)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.audioProcessActivityMonitorDescription)
            }

            Section {
                Button(
                    L10n.openAudioRecognitionTest,
                    systemImage: "waveform.and.mic",
                    action: openAudioRecognitionTest
                )
            } header: {
                Text(L10n.audioRecognitionTest)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.audioRecognitionTestDescription)
            }

            Section {
                Button(
                    L10n.openApplicationLogs,
                    systemImage: "doc.text.magnifyingglass",
                    action: openApplicationLogs
                )
            } header: {
                Text(L10n.applicationLogs)
                    .font(.dahliaSectionHeader)
            } footer: {
                Text(L10n.applicationLogsDescription)
            }
        }
        .formStyle(.grouped)
        .font(.dahliaBody)
        .task {
            guard let audioProcessMonitor else { return }
            isAudioProcessMonitorRunning = await audioProcessMonitor.isMonitoring()
        }
    }

    private func openAudioRecognitionTest() {
        openWindow(id: WindowID.audioRecognitionTest)
    }

    private func openApplicationLogs() {
        openWindow(id: WindowID.applicationLogs)
    }

    private func toggleAudioProcessActivityMonitor() {
        guard let audioProcessMonitor else { return }
        Task {
            if await audioProcessMonitor.isMonitoring() {
                await audioProcessMonitor.stopMonitoring()
            } else {
                await audioProcessMonitor.startMonitoring()
            }
            isAudioProcessMonitorRunning = await audioProcessMonitor.isMonitoring()
        }
    }
}
