import AppKit
import DahliaDomain
import Foundation

@MainActor
package enum BackupRelaunchCoordinator {
    package static func relaunchAfterTermination(restoreState: BackupRestoreState) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
            "dahlia-relaunch",
            String(ProcessInfo.processInfo.processIdentifier),
            Bundle.main.bundleURL.path,
        ]
        do {
            try process.run()
            NSApplication.shared.terminate(nil)
        } catch {
            restoreState.cancelPreparation()
            FeatureErrorReporter.capture(error, context: ["source": "backupRestoreRelaunch"])
        }
    }
}
