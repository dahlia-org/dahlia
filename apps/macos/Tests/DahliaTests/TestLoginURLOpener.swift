import Foundation
@testable import Dahlia
@testable import DahliaUI

@MainActor
final class TestLoginURLOpener: LoginURLOpening {
    private let result: Bool
    private(set) var openedURLs: [URL] = []

    init(result: Bool = true) {
        self.result = result
    }

    func open(_ url: URL) -> Bool {
        openedURLs.append(url)
        return result
    }
}
