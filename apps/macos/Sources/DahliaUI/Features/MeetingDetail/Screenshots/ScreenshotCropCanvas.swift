import CoreGraphics
import DahliaFoundation
import SwiftUI

package struct ScreenshotCropCanvas: View {
    package let image: CGImage
    package let size: CGSize
    @Binding package var selection: CGRect
    package let isSaving: Bool
    @State private var dragOrigin: CGRect?

    package var body: some View {
        let rect = CGRect(
            x: selection.minX * size.width, y: selection.minY * size.height,
            width: selection.width * size.width, height: selection.height * size.height
        )
        return ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(rect)
            }
            .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            Rectangle()
                .fill(.clear)
                .overlay { Rectangle().stroke(.white, lineWidth: 2) }
                .frame(width: rect.width, height: rect.height)
                .contentShape(.rect)
                .gesture(drag(.move, size: size))
                .accessibilityLabel(ScreenshotCropL10n.cropSelection)
                .focusable()
                .onMoveCommand { move($0, handle: .move) }
                .offset(x: rect.minX, y: rect.minY)
            ForEach(ScreenshotCropGeometry.Handle.allCases.filter { $0 != .move }, id: \.self) { handle in
                let point = ScreenshotCropGeometry.point(for: handle, in: rect)
                Circle().fill(.white).frame(width: 12, height: 12)
                    .frame(width: 28, height: 28).contentShape(.rect)
                    .gesture(drag(handle, size: size))
                    .accessibilityLabel(handleTitle(handle))
                    .focusable()
                    .onMoveCommand { move($0, handle: handle) }
                    .position(point)
            }
        }
        .frame(width: size.width, height: size.height)
        .disabled(isSaving)
    }

    private func drag(_ handle: ScreenshotCropGeometry.Handle, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard !isSaving, size.width > 0, size.height > 0 else { return }
                if dragOrigin == nil { dragOrigin = selection }
                selection = ScreenshotCropGeometry.adjusted(
                    dragOrigin ?? selection,
                    by: CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height),
                    handle: handle, minimum: minimumSize
                )
            }
            .onEnded { _ in dragOrigin = nil }
    }

    private var minimumSize: CGSize {
        CGSize(width: 1 / CGFloat(image.width), height: 1 / CGFloat(image.height))
    }

    private func move(_ direction: MoveCommandDirection, handle: ScreenshotCropGeometry.Handle) {
        guard !isSaving else { return }
        let delta: CGSize = switch direction {
        case .left: CGSize(width: -0.01, height: 0)
        case .right: CGSize(width: 0.01, height: 0)
        case .up: CGSize(width: 0, height: -0.01)
        case .down: CGSize(width: 0, height: 0.01)
        @unknown default: .zero
        }
        selection = ScreenshotCropGeometry.adjusted(selection, by: delta, handle: handle, minimum: minimumSize)
    }

    private func handleTitle(_ handle: ScreenshotCropGeometry.Handle) -> String {
        switch handle {
        case .topLeft: ScreenshotCropL10n.cropTopLeft
        case .topRight: ScreenshotCropL10n.cropTopRight
        case .bottomLeft: ScreenshotCropL10n.cropBottomLeft
        case .bottomRight: ScreenshotCropL10n.cropBottomRight
        case .move: ScreenshotCropL10n.cropSelection
        }
    }

}
