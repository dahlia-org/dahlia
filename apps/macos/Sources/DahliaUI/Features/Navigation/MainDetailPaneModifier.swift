import SwiftUI

package extension View {
    func mainDetailPane() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.dahliaWindowBackground)
            .layoutPriority(1)
    }
}
