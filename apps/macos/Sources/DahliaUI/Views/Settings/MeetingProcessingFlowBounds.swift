import SwiftUI

package struct MeetingProcessingFlowBounds: PreferenceKey {
    package static let defaultValue: [MeetingProcessingFlow.Node: Anchor<CGRect>] = [:]

    package static func reduce(
        value: inout [MeetingProcessingFlow.Node: Anchor<CGRect>],
        nextValue: () -> [MeetingProcessingFlow.Node: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}
