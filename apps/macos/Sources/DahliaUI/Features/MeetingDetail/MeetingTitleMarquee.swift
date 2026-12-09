import SwiftUI

package struct MeetingTitleMarquee: View {
    package let isHovered: Bool
    package let title: Text

    /// Only the hovered row measures and animates; every other row in a scrolling list stays a plain truncated line.
    package var body: some View {
        if isHovered {
            HoveredTitleMarquee(title: title)
        } else {
            title
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

}

private struct HoveredTitleMarquee: View {
    private static var pointsPerSecond: CGFloat { 32 }

    package let title: Text

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var titleWidth: CGFloat = 0
    @State private var separatorWidth: CGFloat = 0
    @State private var viewportWidth: CGFloat = 0
    @State private var scrollStartedAt: Date?

    package var body: some View {
        TimelineView(.animation(paused: !isScrolling)) { timeline in
            Group {
                if isScrolling {
                    scrollingTitle(at: timeline.date)
                } else {
                    title
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            // Measure a width that does not depend on the shown branch; a truncated title is narrower than its proposal.
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.width
            } action: { width in
                viewportWidth = width
                updateScrollStart()
            }
        }
        .background {
            title
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .hidden()
                .accessibilityHidden(true)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.width
                } action: { width in
                    titleWidth = width
                    updateScrollStart()
                }
        }
        .onChange(of: reduceMotion) { _, _ in
            updateScrollStart()
        }
        .onDisappear { scrollStartedAt = nil }
    }

    private var titleOverflowsViewport: Bool {
        titleWidth - viewportWidth > 1
    }

    private var isScrolling: Bool {
        titleOverflowsViewport && !reduceMotion
    }

    private func updateScrollStart() {
        scrollStartedAt = isScrolling ? Date() : nil
    }

    private func scrollingTitle(at date: Date) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                title
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text(verbatim: " ")
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        geometry.size.width
                    } action: { separatorWidth = $0 }

                title
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityHidden(true)
            }
            .offset(x: horizontalOffset(at: date))
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(true)
        .allowsHitTesting(false)
    }

    private func horizontalOffset(at date: Date) -> CGFloat {
        guard isScrolling, let scrollStartedAt else { return 0 }
        let travelDistance = titleWidth + separatorWidth
        guard travelDistance > 0 else { return 0 }
        let elapsed = max(0, date.timeIntervalSince(scrollStartedAt))
        let distance = CGFloat(elapsed) * Self.pointsPerSecond
        return -distance.truncatingRemainder(dividingBy: travelDistance)
    }
}
