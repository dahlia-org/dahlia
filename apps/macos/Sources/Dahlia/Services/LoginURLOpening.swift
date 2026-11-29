import Foundation

@MainActor
protocol LoginURLOpening {
    func open(_ url: URL) -> Bool
}
