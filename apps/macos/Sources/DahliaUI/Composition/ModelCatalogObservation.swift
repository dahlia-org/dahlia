import DahliaFoundation
import SwiftUI

extension View {
    func onModelCatalogChange(_ changes: RevisionSignal, perform: @escaping @MainActor () async -> Void) -> some View {
        task {
            for await _ in changes.updates().dropFirst() {
                await perform()
            }
        }
    }
}
