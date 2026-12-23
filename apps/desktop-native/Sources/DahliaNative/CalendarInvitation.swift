import EventKit
import Foundation

enum CalendarInvitation: String, Encodable {
    case unavailable, series, allowed

    init(_ item: EKEvent) {
        guard item.responds(to: NSSelectorFromString("allowsParticipationStatusModifications")),
              item.responds(to: NSSelectorFromString("responseMustApplyToAll")),
              item.responds(to: NSSelectorFromString("setParticipationStatus:")),
              item.value(forKey: "allowsParticipationStatusModifications") as? Bool == true
        else {
            self = .unavailable
            return
        }
        self = item.value(forKey: "responseMustApplyToAll") as? Bool == false ? .allowed : .series
    }

    static func apply(_ response: CalendarMutation.Response, to item: EKEvent) throws {
        guard CalendarInvitation(item) == .allowed else { throw NativeError("Invitation cannot be answered") }
        let status: EKParticipantStatus = switch response {
        case .accepted: .accepted
        case .tentative: .tentative
        case .declined: .declined
        }
        item.setValue(status.rawValue, forKey: "participationStatus")
    }
}
