import DahliaFoundation
import Foundation

package struct PiModelsChanged: EmptyNotificationMessage {
    package typealias Subject = NSObject
    package static let name = Notification.Name("DahliaPiModelsDidChange")
    package init() {}
}
