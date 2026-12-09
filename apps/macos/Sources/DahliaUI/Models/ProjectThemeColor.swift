import DahliaFoundation
import SwiftUI

package extension ProjectThemeColor {
    var color: Color {
        switch self {
        case .neutral: .primary
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        }
    }

}
