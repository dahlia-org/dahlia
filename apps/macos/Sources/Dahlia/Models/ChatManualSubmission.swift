import Foundation

struct ChatComposerSnapshot: Equatable, Sendable {
    let draft: String
    let referenceIDs: [UUID]
    let images: [ChatImageAttachment]
    var threadReferences: [ChatThreadSummary] = []

    var threadReferenceIDs: [String] { threadReferences.map(\.id) }
}

struct ChatManualSubmission: Identifiable, Equatable, Sendable {
    let id: UUID
    var clearsComposerOnDelivery = true
    var deliveryMode: ChatDeliveryMode
    var startsFreshSession: Bool
    let text: String
    let images: [ChatImageAttachment]
    let composerSnapshot: ChatComposerSnapshot?
    let includesCurrentContext: Bool
    let meetingTarget: ChatMeetingTarget?

    init(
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
