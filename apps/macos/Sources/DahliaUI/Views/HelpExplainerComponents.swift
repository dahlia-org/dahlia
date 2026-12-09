import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ExplainerLead: View {
    package let text: String
    package init(_ text: String) { self.text = text }

    package var body: some View {
        Text(text)
            .font(.dahliaTitle3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

package struct ExplainerBody: View {
    package let text: String
    package init(_ text: String) { self.text = text }

    package var body: some View {
        Text(text)
            .font(.dahliaBody)
            .fixedSize(horizontal: false, vertical: true)
    }
}

package struct ExplainerNote: View {
    package let text: String
    package init(_ text: String) { self.text = text }

    package var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.dahliaSecondary)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

package struct ExplainerSection<Content: View>: View {
    package let title: String
    @ViewBuilder let content: Content

    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.dahliaHeadline)
                .accessibilityAddTraits(.isHeader)
            content
        }
    }

    package init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content()
    }
}

package struct ExplainerDiagram<Content: View>: View {
    @ViewBuilder let content: Content

    package var body: some View {
        ScrollView(.horizontal) {
            content
                .frame(width: 678)
                .padding(16)
        }
        .background(DahliaDesign.contentHighlightColor.opacity(0.5), in: .rect(cornerRadius: DahliaDesign.Card.regularCornerRadius))
    }

    package init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content()
    }
}

package struct ExplainerStageLabel: View {
    package let text: String
    package init(_ text: String) { self.text = text }

    package var body: some View {
        Text(text)
            .font(.dahliaSectionHeader)
            .foregroundStyle(.secondary)
            .accessibilityHidden(text.trimmingCharacters(in: .whitespaces).isEmpty)
    }
}

package struct ExplainerNode: View {
    package init(image: Image, title: String, caption: String? = nil, tint: Color) {
        self.image = image
        self.title = title
        self.caption = caption
        self.tint = tint
    }

    package let image: Image
    package let title: String
    package var caption: String?
    package let tint: Color

    package init(systemImage: String, title: String, caption: String? = nil, tint: Color) {
        self.init(image: Image(systemName: systemImage), title: title, caption: caption, tint: tint)
    }

    private var iconSize: CGFloat { DahliaTypography.size(offset: 6) }

    package var body: some View {
        VStack(spacing: 4) {
            image
                .resizable()
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title)
                .font(.dahliaHeadline)
            if let caption {
                Text(caption)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint.opacity(0.1), in: .rect(cornerRadius: DahliaDesign.Card.compactCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Card.compactCornerRadius)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

package struct ExplainerArrow: View {
    package enum Direction { case forward, backward }

    package var axis: Axis = .horizontal
    package var direction: Direction = .forward
    package var label: String?

    package var body: some View {
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.dahliaBody)
                .foregroundStyle(.secondary)
            if let label {
                Text(label)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .accessibilityHidden(label == nil)
    }

    private var symbol: String {
        switch (axis, direction) {
        case (.horizontal, .forward): "arrow.right"
        case (.horizontal, .backward): "arrow.left"
        case (.vertical, .forward): "arrow.down"
        case (.vertical, .backward): "arrow.up"
        }
    }

}

package struct ExplainerFunnelStep: View {
    package let number: Int
    package let text: String
    package let widthFraction: CGFloat

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number.formatted())
                .font(.dahliaHeadline)
                .foregroundStyle(.orange)
            Text(text)
                .font(.dahliaBody)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.orange.opacity(0.1 + 0.08 * Double(number)), in: .rect(cornerRadius: DahliaDesign.Card.compactCornerRadius))
        .frame(maxWidth: 640 * widthFraction)
    }

}

package struct ExplainerCapabilityDot: View {
    package init(_ systemImage: String, tint: Color, isOn: Bool, isPartial: Bool = false) {
        self.systemImage = systemImage
        self.tint = tint
        self.isOn = isOn
        self.isPartial = isPartial
    }

    package let systemImage: String
    package let tint: Color
    package let isOn: Bool
    /// Drawn hollow with a dashed ring: usable only in part, such as read only.
    package let isPartial: Bool

    package var body: some View {
        Image(systemName: systemImage)
            .font(.dahliaSecondary)
            .foregroundStyle(isOn ? tint : Color.secondary.opacity(0.3))
            .frame(width: 24, height: 24)
            .background(isOn && !isPartial ? tint.opacity(0.15) : .clear, in: .circle)
            .overlay {
                Circle().strokeBorder(
                    isOn ? tint.opacity(isPartial ? 0.7 : 0.4) : Color.secondary.opacity(0.2),
                    style: StrokeStyle(lineWidth: 1, dash: isPartial ? [3, 2] : [])
                )
            }
            .accessibilityHidden(!isOn)
    }
}

package struct ExplainerChip: View {
    package init(_ text: String, tint: Color) { self.text = text
        self.tint = tint
    }

    package let text: String
    package let tint: Color

    package var body: some View {
        Text(text)
            .font(.dahliaSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.15), in: .capsule)
            .overlay { Capsule().strokeBorder(tint.opacity(0.4), lineWidth: 1) }
    }
}

/// A wide strip for a place many nodes reach, such as the outside world or Dahlia's own data.
package struct ExplainerBand: View {
    package let systemImage: String
    package let title: String
    package let caption: String
    package let tint: Color

    package var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(title).font(.dahliaHeadline)
            Text(caption)
                .font(.dahliaSecondary)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.1), in: .rect(cornerRadius: DahliaDesign.Card.compactCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Card.compactCornerRadius)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

}

/// A frame around nodes that behave the same, with what sets them apart underneath.
package struct ExplainerGroup<Content: View>: View {
    package let title: String
    package let footer: String
    package let tint: Color
    @ViewBuilder let content: Content

    package var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.dahliaSectionHeader)
                .foregroundStyle(tint)
                .fixedSize()
            HStack(spacing: 8) { content }
                .fixedSize(horizontal: false, vertical: true)
            ExplainerChip(footer, tint: tint)
                .fixedSize()
        }
        .padding(8)
        .background(tint.opacity(0.05), in: .rect(cornerRadius: DahliaDesign.Card.regularCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: DahliaDesign.Card.regularCornerRadius)
                .strokeBorder(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1.5))
        }
    }

    package init(title: String, footer: String, tint: Color, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.footer = footer
        self.tint = tint
        self.content = content()
    }
}

/// A vertical access line between a node and the bands above and below it. Heads point where data goes.
package struct ExplainerLink: View {
    package var towardTop: Bool
    package var towardBottom = false
    package let label: String

    package init(towardTop: Bool, towardBottom: Bool = false, label: String) {
        self.towardTop = towardTop
        self.towardBottom = towardBottom || !towardTop
        self.label = label
    }

    package var body: some View {
        ExplainerLine(axis: .vertical, startHead: towardTop, endHead: towardBottom)
            .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            .frame(width: 12, height: 40)
            .overlay(alignment: .leading) {
                Text(label)
                    .font(.dahliaSecondary)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .offset(x: 16)
            }
            .accessibilityElement()
            .accessibilityLabel(label)
    }
}

/// A horizontal hand-off that stretches across the gap, labelled with what it carries.
package struct ExplainerFlow: View {
    package let forward: String
    package var backward: String?

    package var body: some View {
        VStack(spacing: 6) {
            line(forward, startHead: false)
            if let backward { line(backward, startHead: true) }
        }
        .padding(.horizontal, 6)
        .frame(width: 68)
    }

    private func line(_ label: String, startHead: Bool) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.dahliaSecondary)
                .foregroundStyle(.secondary)
                .fixedSize()
            ExplainerLine(axis: .horizontal, startHead: startHead, endHead: !startHead)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                .frame(height: 12)
        }
        .accessibilityElement()
        .accessibilityLabel(label)
    }

}

package struct ExplainerLine: Shape {
    package let axis: Axis
    package var startHead = false
    package var endHead = true

    package func path(in rect: CGRect) -> Path {
        let start = axis == .horizontal ? CGPoint(x: rect.minX, y: rect.midY) : CGPoint(x: rect.midX, y: rect.minY)
        let end = axis == .horizontal ? CGPoint(x: rect.maxX, y: rect.midY) : CGPoint(x: rect.midX, y: rect.maxY)
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        func head(at tip: CGPoint, from base: CGPoint) {
            let angle = atan2(tip.y - base.y, tip.x - base.x)
            for turn in [0.8 * CGFloat.pi, -0.8 * CGFloat.pi] {
                path.move(to: tip)
                path.addLine(to: CGPoint(x: tip.x + 6 * cos(angle + turn), y: tip.y + 6 * sin(angle + turn)))
            }
        }
        if startHead { head(at: start, from: end) }
        if endHead { head(at: end, from: start) }
        return path
    }

}
