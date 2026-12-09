import SwiftUI

package struct ChatIconButton: View {
    package let label: String
    package let systemImage: String
    package var size = ChatDesign.headerControlSize
    package let action: () -> Void

    @State private var isHovering = false

    package var body: some View {
        Button(action: action) {
            // クリック判定はラベルの形で決まる。frame と contentShape をボタンの外に置くと
            // グリフの矩形しか反応せず、minus のように背の低い記号はほとんど押せなくなる。
            Label(label, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .dahliaFixedSymbol()
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            isHovering ? DahliaDesign.contentHighlightColor : .clear,
            in: RoundedRectangle(cornerRadius: DahliaDesign.Highlight.regularCornerRadius)
        )
        .onHover { isHovering = $0 }
        .help(label)
    }

}
