import Foundation
import Testing
@testable import DahliaNative

@Test func meetingNoticeUsesTheVisibleBottomCornerAndScalesForLargeText() throws {
    let message = #"{"kind":"calendar","theme":"dark","textSize":18,"label":"Dahlia","title":"朝会","detail":"10:00","precaution":"Mac","actions":[{"action":"record","label":"録音"},{"action":"dismiss","label":"閉じる"}]}"#
    let notice = try JSONDecoder().decode(MeetingNotice.self, from: Data(message.utf8))
    #expect(notice.valid)
    let screen = CGRect(x: -1440, y: 80, width: 1440, height: 870)
    let frame = notice.frame(on: screen, height: 180.4)
    #expect(frame.width == 416)
    #expect(frame.maxX == screen.maxX - 18)
    #expect(frame.minY == screen.minY + 18)
    #expect(frame.height == 181)
    let compact = CGRect(x: 0, y: 0, width: 385, height: 460)
    #expect(compact.contains(notice.frame(on: compact, height: 560)))
    let duplicate = message.replacingOccurrences(of: "record", with: "dismiss")
    #expect(try !JSONDecoder().decode(MeetingNotice.self, from: Data(duplicate.utf8)).valid)
    let unknown = message.replacingOccurrences(of: "record", with: "unexpected")
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(MeetingNotice.self, from: Data(unknown.utf8)) }
}
