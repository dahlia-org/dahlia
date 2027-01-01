import Foundation
import Testing
@testable import DahliaNative

@Test func captionFrameKeepsTheLatestTextOnScreenAfterResizingOrDisconnectingADisplay() throws {
    let screen = CGRect(x: -1440, y: 80, width: 1440, height: 870)
    let small = CGSize(width: 720, height: 68)
    let initial = CaptionFrame.layout(fitting: small, on: screen, anchor: nil)
    #expect(initial.midX == screen.midX)
    #expect(initial.minY == screen.minY + 96)
    let moved = CGPoint(x: -1100, y: 790)
    let wrapped = CaptionFrame.layout(fitting: CGSize(width: 720, height: 210), on: screen, anchor: moved)
    #expect(wrapped.minX == moved.x)
    #expect(wrapped.maxY == moved.y)
    let compact = CGRect(x: 0, y: 0, width: 640, height: 430)
    let restored = CaptionFrame.layout(fitting: small, on: compact, anchor: moved)
    #expect(compact.contains(restored))
    #expect(restored.width == 624)
    let message = #"{"language":"ja","textSize":14,"anchor":[-1100,790],"mic":[{"text":"こんにちは","partial":true,"translation":"Hello"}]}"#
    let frame = try JSONDecoder().decode(CaptionFrame.self, from: Data(message.utf8))
    #expect(frame.anchor == moved)
    #expect(frame.mic?.first?.translation == "Hello")
    #expect(frame.system == nil)
}
