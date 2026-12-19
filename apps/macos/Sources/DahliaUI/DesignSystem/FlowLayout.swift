import SwiftUI

/// サブビューを水平に並べ、幅を超えたら自動折り返しするレイアウト。
package struct FlowLayout: Layout {
    package var spacing: CGFloat = 6
    package var rowSpacing: CGFloat?
    package var alignment: HorizontalAlignment = .leading

    private var effectiveRowSpacing: CGFloat { rowSpacing ?? spacing }

    package func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let result = layout(in: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? result.maxX, height: result.height)
    }

    package func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let result = layout(in: bounds.width, subviews: subviews)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                proposal: .unspecified
            )
        }
    }

    private struct LayoutResult {
        package var positions: [CGPoint]
        package var maxX: CGFloat
        package var height: CGFloat

    }

    private func layout(in maxWidth: CGFloat, subviews: Subviews) -> LayoutResult {
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        var rowStart = 0

        func alignRow() {
            guard alignment != .leading, maxWidth.isFinite else { return }
            let remaining = max(0, maxWidth - (x - spacing))
            let offset = alignment == .trailing ? remaining : remaining / 2
            for index in rowStart ..< positions.count {
                positions[index].x += offset
            }
        }

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                alignRow()
                rowStart = positions.count
                x = 0
                y += rowHeight + effectiveRowSpacing
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
        }

        alignRow()
        return LayoutResult(positions: positions, maxX: maxX, height: y + rowHeight)
    }

}
