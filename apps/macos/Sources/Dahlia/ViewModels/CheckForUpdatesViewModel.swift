import Combine
import Observation
import Sparkle

/// Sparkle の KVO 状態を SwiftUI のメニュー項目へ公開する。
@MainActor
@Observable
final class CheckForUpdatesViewModel {
    private(set) var canCheckForUpdates = false

    @ObservationIgnored private var subscription: AnyCancellable?

    init(updater: SPUUpdater) {
        subscription = updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
    }
}
