import CoreGraphics
import DahliaFoundation
import SwiftUI

package struct ScreenshotCropCanvas: View {
    package let image: CGImage
    package let size: CGSize
    @Binding package var selection: CGRect
    package let isSaving: Bool
    @GestureState private var dragSelection: CGRect?

    package var body: some View {
        let displayed = dragSelection ?? selection
        let rect = CGRect(
            x: displayed.minX * size.width, y: displayed.minY * size.height,
            width: displayed.width * size.width, height: displayed.height * size.height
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
                .pointerStyle(isSaving ? .default : (dragSelection == nil ? .grabIdle : .grabActive))
                .offset(x: rect.minX, y: rect.minY)
            ForEach(ScreenshotCropGeometry.Handle.allCases.filter { $0 != .move }, id: \.self) { handle in
                let point = ScreenshotCropGeometry.point(for: handle, in: rect)
                Circle().fill(.white).frame(width: 12, height: 12)
                    .frame(width: 28, height: 28).contentShape(.rect)
                    .gesture(drag(handle, size: size))
                    .accessibilityLabel(handleTitle(handle))
                    .focusable()
                    .onMoveCommand { move($0, handle: handle) }
                    .pointerStyle(isSaving ? .default : .rectSelection)
                    .position(point)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "screenshotCropCanvas")
        .transaction { $0.animation = nil }
        .disabled(isSaving)
    }

    private func drag(_ handle: ScreenshotCropGeometry.Handle, size: CGSize) -> some Gesture {
        // The handles move during a drag; translations must stay in the stationary image coordinate space.
        DragGesture(minimumDistance: 0, coordinateSpace: .named("screenshotCropCanvas"))
            .updating($dragSelection) { value, draft, transaction in
                guard !isSaving, size.width > 0, size.height > 0 else { return }
                transaction.animation = nil
                draft = ScreenshotCropGeometry.adjusted(
                    selection,
                    by: CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height),
                    handle: handle, minimum: minimumSize
                )
            }
            .onEnded { value in
                guard !isSaving, size.width > 0, size.height > 0 else { return }
                selection = ScreenshotCropGeometry.adjusted(
                    selection,
                    by: CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height),
                    handle: handle, minimum: minimumSize
                )
            }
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
