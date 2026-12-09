import DahliaAI
import DahliaDomain
import DahliaFoundation
import Foundation

package struct ChatComposerSnapshot: Equatable, Sendable {
    package let draft: String
    package let referenceIDs: [UUID]
    package let images: [ChatImageAttachment]
    package var threadReferences: [ChatThreadSummary] = []

    package var threadReferenceIDs: [String] { threadReferences.map(\.id) }

    package init(draft: String, referenceIDs: [UUID], images: [ChatImageAttachment], threadReferences: [ChatThreadSummary] = []) {
        self.draft = draft
        self.referenceIDs = referenceIDs
        self.images = images
        self.threadReferences = threadReferences
    }
}

package struct ChatManualSubmission: Identifiable, Equatable, Sendable {
    package let id: UUID
    package var clearsComposerOnDelivery = true
    package var deliveryMode: ChatDeliveryMode
    package var startsFreshSession: Bool
    package let text: String
    package let images: [ChatImageAttachment]
    package let composerSnapshot: ChatComposerSnapshot?
    package let includesCurrentContext: Bool
    package let meetingTarget: ChatMeetingTarget?

    package init(
        id: UUID = .v7(),
        deliveryMode: ChatDeliveryMode = .steer,
        startsFreshSession: Bool = false,
        text: String,
        images: [ChatImageAttachment],
        composerSnapshot: ChatComposerSnapshot? = nil,
        includesCurrentContext: Bool = true,
        meetingTarget: ChatMeetingTarget? = nil
    ) {
        self.id = id
        self.deliveryMode = deliveryMode
        self.startsFreshSession = startsFreshSession
        self.text = text
        self.images = images
        self.composerSnapshot = composerSnapshot
        self.includesCurrentContext = includesCurrentContext
        self.meetingTarget = meetingTarget
    }
}
