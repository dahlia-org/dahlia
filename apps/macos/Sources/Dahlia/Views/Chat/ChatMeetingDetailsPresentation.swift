import Foundation
import Observation

@MainActor
@Observable
final class ChatMeetingDetailsPresentation {
    enum Mode: Equatable, Sendable {
        case hover, explicit
    }

    struct Request: Equatable, Sendable {
        let meetingID: UUID
        let generation: UInt64
        let mode: Mode
    }

    enum State {
        case closed
        case loading
        case loaded(MeetingSidebarHoverCard)
        case unavailable
    }

    private(set) var request: Request?
    private(set) var state: State = .closed
    private var generation: UInt64 = 0

    var isPresented: Bool { request != nil }
    var isExplicit: Bool { request?.mode == .explicit }

    func present(_ meetingID: UUID, mode: Mode) {
        generation &+= 1
        state = .loading
        request = Request(meetingID: meetingID, generation: generation, mode: mode)
    }

    func dismiss() {
        request = nil
        state = .closed
    }

    func load(_ request: Request, using provider: (UUID) async -> MeetingSidebarHoverCard?) async {
        guard self.request == request, !Task.isCancelled else { return }
        let card = await provider(request.meetingID)
        guard self.request == request, !Task.isCancelled else { return }
        if let card {
            state = .loaded(card)
        } else if isExplicit {
            state = .unavailable
        } else {
            dismiss()
        }
    }
}
