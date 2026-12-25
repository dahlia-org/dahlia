import SwiftUI

package struct DahliaWindowHeader<Content: View>: View {
    package let reservesWindowControls: Bool
    package let allowsWindowDragging: Bool
    package let background: AnyShapeStyle
    @ViewBuilder let content: Content

    @State private var helpController = DahliaWindowHeaderHelpController()

    /// A nil `backgroundColor` paints the theme's window background.
    package init(
        reservesWindowControls: Bool = false,
        allowsWindowDragging: Bool = true,
        backgroundColor: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.reservesWindowControls = reservesWindowControls
        self.allowsWindowDragging = allowsWindowDragging
        background = backgroundColor.map(AnyShapeStyle.init) ?? AnyShapeStyle(.dahliaWindowBackground)
        self.content = content()
    }

    package var body: some View {
        HStack(spacing: DahliaDesign.windowHeaderGroupSpacing) {
            if reservesWindowControls {
                Color.clear
                    .frame(width: DahliaDesign.windowControlsLeadingInset)
                    .accessibilityHidden(true)
            }
            content
        }
        .padding(.horizontal, DahliaDesign.windowHeaderHorizontalPadding)
        .frame(maxWidth: .infinity)
        .frame(height: DahliaDesign.windowHeaderHeight)
        .background {
            if allowsWindowDragging {
                Rectangle().fill(background)
                    .contentShape(.rect)
                    .gesture(WindowDragGesture())
                    .allowsWindowActivationEvents(true)
            } else {
                Rectangle().fill(background)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .coordinateSpace(name: DahliaWindowHeaderHelpLayout.coordinateSpaceName)
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.bounds(of: .named(DahliaWindowHeaderHelpLayout.windowCoordinateSpaceName))
                ?? geometry.frame(in: .local)
        } action: { bounds in
            helpController.updateWindowBounds(bounds)
        }
        .environment(helpController)
    }
}
