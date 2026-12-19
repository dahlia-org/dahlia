#if canImport(Testing)
    import AppKit
    import SwiftUI
    import Testing
    @testable import DahliaUI

    @MainActor struct FlowLayoutTests {
        @Test(arguments: [HorizontalAlignment.leading, .center, .trailing])
        func wrappedRowsHonorTheirAlignment(alignment: HorizontalAlignment) async throws {
            var frames: [Int: CGRect] = [:]
            let host = NSHostingView(rootView: FlowLayout(spacing: 6, alignment: alignment) {
                ForEach(0 ..< 3) { index in
                    Color.clear.frame(width: 60, height: 20)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("flow")) } action: { frames[index] = $0 }
                }
            }
            .coordinateSpace(name: "flow")
            .frame(width: 150, height: 80, alignment: .topLeading))
            host.frame = CGRect(x: 0, y: 0, width: 150, height: 80)
            let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            try #require(await pollUntil { frames.count == 3 })
            let first = try #require(frames[0]), last = try #require(frames[2])
            #expect(last.minY > first.maxY)
            #expect(last.minX == (alignment == .trailing ? 90 : alignment == .center ? 45 : 0))
        }
    }
#endif
