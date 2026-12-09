import Foundation
@testable import DahliaUI

extension TestChatFixtures {
    @MainActor
    static func appSettings() -> AppSettings {
        let defaults = UserDefaults(suiteName: "TestCodexChatFixtures.\(UUID().uuidString)")!
        return AppSettings(generalDefaults: defaults)
    }

}
