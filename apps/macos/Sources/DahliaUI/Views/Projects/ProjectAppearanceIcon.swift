import DahliaFoundation
import SwiftUI

package struct ProjectAppearanceIcon: View {
    package let appearance: ProjectAppearance

    package var body: some View {
        Image(systemName: appearance.icon.systemImageName)
            .dahliaFixedSymbol()
            .foregroundStyle(appearance.color.color)
            .frame(width: 18)
            .accessibilityHidden(true)
    }

}
