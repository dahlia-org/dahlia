import AppKit
import DahliaFoundation
import SwiftUI

package struct MainChatSplitView<Content: View, Sidebar: View>: View {
    private static var animationDuration: TimeInterval { 0.3 }

    package let width: CGFloat
    package let contentMinimumWidth: CGFloat
    package let isVisible: Bool
    package let animatesVisibilityChanges: Bool
    package let onWidthChange: (CGFloat) -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let sidebar: Sidebar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var resizeTranslation: CGFloat = 0

    package var body: some View {
        GeometryReader { geometry in
            let restingSidebarWidth = MainChatSidebarLayout.effectiveWidth(
                width,
                availableWidth: geometry.size.width,
                contentMinimumWidth: contentMinimumWidth
            )
            let sidebarWidth = MainChatSidebarLayout.effectiveWidth(
                restingSidebarWidth - resizeTranslation,
                availableWidth: geometry.size.width,
                contentMinimumWidth: contentMinimumWidth
            )
            let visibleSidebarWidth = isVisible ? sidebarWidth : 0
            let visibilityTransition: AnyTransition = animatesVisibilityChanges
                ? .move(edge: .trailing)
                : .identity

            ZStack(alignment: .trailing) {
                content
                    .frame(
                        width: max(geometry.size.width - visibleSidebarWidth, 0),
                        height: geometry.size.height
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isVisible {
                    sidebar
                        .frame(width: sidebarWidth, height: geometry.size.height)
                        .background {
                            Color(nsColor: .windowBackgroundColor)
                                .ignoresSafeArea()
                        }
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(width: 1)
                        }
                        .transition(visibilityTransition)

                    resizeHandle(
                        currentWidth: sidebarWidth,
                        restingWidth: restingSidebarWidth,
                        availableWidth: geometry.size.width
                    )
                    .transition(visibilityTransition)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .animation(
                reduceMotion || !animatesVisibilityChanges
                    ? nil
                    : .smooth(duration: Self.animationDuration),
                value: isVisible
            )
        }
        .frame(minWidth: isVisible ? MainChatSidebarLayout.minimumWidth + contentMinimumWidth : contentMinimumWidth)
    }

    private func resizeHandle(currentWidth: CGFloat, restingWidth: CGFloat, availableWidth: CGFloat) -> some View {
        Color.clear
            .frame(width: 8)
            .contentShape(.rect)
            .offset(x: -currentWidth + 4)
            .gesture(resizeGesture(from: restingWidth, availableWidth: availableWidth))
            .accessibilityElement()
            .accessibilityLabel(L10n.resize)
            .accessibilityValue(Int(currentWidth).formatted())
            .accessibilityAdjustableAction { direction in
                resizeSidebar(direction, from: restingWidth, availableWidth: availableWidth)
            }
            .onContinuousHover { phase in
                (phase == .ended ? NSCursor.arrow : NSCursor.resizeLeftRight).set()
            }
    }

    private func resizeGesture(from width: CGFloat, availableWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($resizeTranslation) { value, translation, transaction in
                transaction.disablesAnimations = true
                translation = value.translation.width
            }
            .onEnded { value in
                onWidthChange(MainChatSidebarLayout.effectiveWidth(
                    width - value.translation.width,
                    availableWidth: availableWidth,
                    contentMinimumWidth: contentMinimumWidth
                ))
            }
    }

    private func resizeSidebar(
        _ direction: AccessibilityAdjustmentDirection,
        from width: CGFloat,
        availableWidth: CGFloat
    ) {
        let adjustment: CGFloat = switch direction {
        case .increment: 10
        case .decrement: -10
        @unknown default: 0
        }
        onWidthChange(MainChatSidebarLayout.effectiveWidth(
            width + adjustment,
            availableWidth: availableWidth,
            contentMinimumWidth: contentMinimumWidth
        ))
    }

    package init(
        width: CGFloat,
        contentMinimumWidth: CGFloat,
        isVisible: Bool,
        animatesVisibilityChanges: Bool,
        onWidthChange: @escaping (CGFloat) -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder sidebar: () -> Sidebar
    ) {
        self.width = width
        self.contentMinimumWidth = contentMinimumWidth
        self.isVisible = isVisible
        self.animatesVisibilityChanges = animatesVisibilityChanges
        self.onWidthChange = onWidthChange
        self.content = content()
        self.sidebar = sidebar()
    }
}
