import Foundation
import Sparkle

private enum Status: Int32 {
    case idle, available, ready, restarting, unavailable
}

@MainActor
private final class Updates: NSObject, SPUUpdaterDelegate {
    static let shared = Updates()

    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )
    private var notify: (@Sendable @convention(c) (Int32) -> Void)?
    private var probing = false
    private var requested = false
    private var resume: (() -> Void)?
    private var available = false

    func start(_ callback: @escaping @Sendable @convention(c) (Int32) -> Void) {
        guard notify == nil else { return }
        notify = callback
        do {
            try controller.updater.start()
        } catch {
            callback(Status.unavailable.rawValue)
            return
        }
        Task {
            while !Task.isCancelled {
                if !controller.updater.sessionInProgress, resume == nil {
                    probing = true
                    controller.updater.checkForUpdateInformation()
                }
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func check() {
        if probing {
            requested = true
        } else if resume == nil {
            controller.updater.checkForUpdates()
        }
    }

    func restart() {
        guard let install = resume else {
            notify?(Status.idle.rawValue)
            return
        }
        resume = nil
        install()
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        available = true
        notify?(Status.available.rawValue)
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        available = false
        notify?(Status.idle.rawValue)
    }

    func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
        forUpdate item: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if choice == .skip { available = false }
    }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock install: @escaping () -> Void
    ) -> Bool {
        resume = install
        notify?(Status.ready.rawValue)
        return true
    }

    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        notify?(Status.restarting.rawValue)
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: (any Error)?) {
        probing = false
        resume = nil
        notify?((available ? Status.available : .idle).rawValue)
        if requested {
            requested = false
            self.check()
        }
    }
}

@_cdecl("dahlia_updates_start")
public func startUpdates(_ callback: @escaping @Sendable @convention(c) (Int32) -> Void) {
    Task { @MainActor in Updates.shared.start(callback) }
}

@_cdecl("dahlia_updates_check")
public func checkUpdates() {
    Task { @MainActor in Updates.shared.check() }
}

@_cdecl("dahlia_updates_restart")
public func restartForUpdate() {
    Task { @MainActor in Updates.shared.restart() }
}
