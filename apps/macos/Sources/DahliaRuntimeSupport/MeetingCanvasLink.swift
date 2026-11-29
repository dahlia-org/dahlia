import Foundation

/// One stable link per Meeting, independent of Canvas deletion and recreation.
public enum MeetingCanvasLink {
    public static func url(meetingID: UUID) -> URL {
        URL(string: "dahlia://meetings/\(TypeID.encode(meetingID, as: .meeting))/canvas")!
    }

    public static func meetingID(from url: URL) -> UUID? {
        let path = url.pathComponents.filter { $0 != "/" }
        guard url.scheme?.lowercased() == "dahlia", url.host?.lowercased() == "meetings",
              path.count == 2, path[1] == "canvas"
        else { return nil }
        return (try? TypeID.decode(path[0], as: .meeting)) ?? UUID(uuidString: path[0])
    }
}
