import SwiftUI

package struct ProjectCalendarNavigationControl: ViewModifier {
    @State private var isHovered = false

    package func body(content: Content) -> some View {
        content
            .font(.dahliaBody)
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
            .background(
                isHovered ? DahliaDesign.contentHighlightColor : .clear,
                in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
            )
            .onHover { isHovered = $0 }
    }

    package init() {}
}

package extension View {
    func projectCalendarNavigationControl() -> some View {
        modifier(ProjectCalendarNavigationControl())
    }
}
