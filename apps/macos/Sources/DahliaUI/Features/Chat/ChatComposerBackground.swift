import SwiftUI

package struct ChatComposerBackground: View {
    package let isDropTargeted: Bool

    package var body: some View {
        RoundedRectangle(cornerRadius: ChatDesign.composerCornerRadius)
            .fill(.background)
            .overlay {
                RoundedRectangle(cornerRadius: ChatDesign.composerCornerRadius)
                    .stroke(borderColor, lineWidth: isDropTargeted ? 2 : 1)
            }
    }

    private var borderColor: Color {
        isDropTargeted ? .accentColor : .secondary.opacity(0.3)
    }

}
