#if canImport(Testing)
    import Combine
    import Foundation
    import Testing
    import UserNotifications
    @testable import Dahlia

    @MainActor
    struct MeetingNotificationResponseTests {
        @Test
        func multipleRejectionsRetainFeedbackWhileOpenOnlyActionContinues() async throws {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: false)
            let feedback = MeetingNotificationFeedback()
            let rejected = [makeMeeting(), makeMeeting()]
            var performed: [String] = []
            configure(service, availability: availability, onUnavailable: feedback.enqueue) { performed.append($0) }
            for meeting in rejected {
                try service.handleResponse(
                    actionIdentifier: "dahlia.meeting.start-recording",
                    payload: JSONEncoder().encode(meeting).base64EncodedString()
                )
            }
            try service.handleResponse(
                actionIdentifier: UNNotificationDefaultActionIdentifier,
                payload: JSONEncoder().encode(makeMeeting()).base64EncodedString()
            )
            availability.isRecording = true
            availability.isStarting = false
            #expect(await pollUntil(timeout: .seconds(2)) { performed == ["open"] })
            #expect(feedback.current?.id == rejected[0].id)
            feedback.acknowledge(rejected[0].id)
            #expect(feedback.current?.id == rejected[1].id)
            feedback.acknowledge(rejected[1].id)
            #expect(feedback.current == nil)
        }

        @Test(arguments: ["dahlia.meeting.start-recording", "dahlia.meeting.join-and-start-recording"], [false, true])
        func successfulStartupRejectsDeferredRecordingButResumesOpen(action: String, isPopup: Bool) async throws {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: false)
            let requested = makeMeeting()
            let opened = makeMeeting()
            var performed: [String] = []
            var rejected: [UUID] = []
            configure(service, availability: availability, onUnavailable: {
                rejected.append($0.id)
                performed.append("unavailable")
            }) { performed.append($0) }
            if isPopup {
                service.performPopupAction(
                    makePopup(requested),
                    action == "dahlia.meeting.start-recording" ? .startRecording : .joinAndStartRecording
                )
            } else {
                try service.handleResponse(actionIdentifier: action, payload: JSONEncoder().encode(requested).base64EncodedString())
            }
            try service.handleResponse(
                actionIdentifier: UNNotificationDefaultActionIdentifier,
                payload: JSONEncoder().encode(opened).base64EncodedString()
            )
            #expect(performed.isEmpty)

            // A succeeds before releasing its start reservation; B must not become an open/join-only action.
            availability.isRecording = true
            availability.isStarting = false
            #expect(await pollUntil(timeout: .seconds(2)) { performed.count == 2 })
            #expect(performed == ["unavailable", "open"])
            #expect(rejected == [requested.id])
            #expect(availability.isRecording)

            // After stopping A, retrying B executes the originally requested operation once.
            availability.isRecording = false
            try service.handleResponse(actionIdentifier: action, payload: JSONEncoder().encode(requested).base64EncodedString())
            #expect(performed == ["unavailable", "open", action == "dahlia.meeting.start-recording" ? "record" : "joinAndRecord"])
            #expect(rejected == [requested.id])
        }

        @Test
        func activeRecordingRejectsImmediateRecordingWithoutBlockingJoinOnly() {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: false)
            availability.isStarting = false
            availability.isRecording = true
            var performed: [String] = []
            configure(service, availability: availability, onUnavailable: { _ in performed.append("unavailable") }) {
                performed.append($0)
            }
            let popup = makePopup(makeMeeting())
            service.performPopupAction(popup, .joinAndStartRecording)
            service.performPopupAction(popup, .join)
            #expect(performed == ["unavailable", "join"])
        }

        @Test(arguments: [false, true])
        func systemAndPopupActionsWaitForNavigation(isFinalizing: Bool) async throws {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: isFinalizing)
            var performed: [String] = []
            configure(service, availability: availability) { performed.append($0) }
            let meeting = makeMeeting()
            let payload = try JSONEncoder().encode(meeting).base64EncodedString()
            for action in [UNNotificationDefaultActionIdentifier, "dahlia.meeting.start-recording", "dahlia.meeting.join-and-start-recording"] {
                service.handleResponse(actionIdentifier: action, payload: payload)
            }
            let popup = makePopup(meeting)
            service.performPopupAction(popup, .startRecording)
            service.performPopupAction(popup, .joinAndStartRecording)
            service.performPopupAction(popup, .join)
            service.performPopupAction(popup, .close)
            #expect(performed == ["join"])

            availability.isStarting = false
            availability.isFinalizing = false
            #expect(await pollUntil(timeout: .seconds(2)) { performed.count == 6 })
            #expect(performed == ["join", "open", "record", "joinAndRecord", "record", "joinAndRecord"])
        }

        @Test
        func configurationRetainsResponsesAndDrainRechecksEachCallback() async throws {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: false)
            let payload = try JSONEncoder().encode(makeMeeting()).base64EncodedString()
            service.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, payload: payload)
            service.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, payload: payload)
            var performed: [String] = []
            configure(service, availability: availability) { action in
                performed.append(action)
                availability.isStarting = true
            }
            #expect(performed.isEmpty)
            availability.isStarting = false
            #expect(await pollUntil(timeout: .seconds(2)) { performed.count == 1 })
            #expect(availability.isStarting)
            #expect(performed == ["open"])
            availability.isStarting = false
            #expect(await pollUntil(timeout: .seconds(2)) { performed.count == 2 })
            #expect(performed == ["open", "open"])
        }

        @Test
        func staleAvailabilityDoesNotDispatchOrReplayCompletedResponse() async throws {
            let service = MeetingNotificationService()
            let availability = Availability(isFinalizing: false)
            let signals = PassthroughSubject<Bool, Never>()
            var performed: [String] = []
            configure(service, availability: availability, signals: signals.eraseToAnyPublisher()) { performed.append($0) }
            let payload = try JSONEncoder().encode(makeMeeting()).base64EncodedString()
            service.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, payload: payload)
            signals.send(true)
            // A new reservation precedes delivery of the earlier availability signal.
            availability.isStarting = true
            signals.send(false)
            var barrierReached = false
            let barrier = signals.receive(on: RunLoop.main).sink { _ in barrierReached = true }
            signals.send(true)
            #expect(await pollUntil(timeout: .seconds(2)) { barrierReached })
            #expect(performed.isEmpty)
            availability.isStarting = false
            signals.send(false)
            signals.send(true)
            #expect(await pollUntil(timeout: .seconds(2)) { performed.count == 1 })
            signals.send(false)
            signals.send(true)
            barrierReached = false
            #expect(await pollUntil(timeout: .seconds(2)) { barrierReached })
            #expect(performed == ["open"])
            withExtendedLifetime(barrier) {}
        }

        private func configure(
            _ service: MeetingNotificationService,
            availability: Availability,
            signals: AnyPublisher<Bool, Never>? = nil,
            onUnavailable: @escaping (DetectedMeeting) -> Void = { _ in },
            perform: @escaping (String) -> Void
        ) {
            service.configure(
                canHandleResponse: { availability.canNavigate },
                canStartRecording: { availability.canNavigate && !availability.isRecording },
                responseAvailability: signals ?? availability.$isStarting.combineLatest(availability.$isFinalizing)
                    .map { !$0 && !$1 }.eraseToAnyPublisher(),
                onRecordingUnavailable: onUnavailable,
                onOpenMeeting: { _ in perform("open") },
                onStartRecording: { _ in perform("record") },
                onJoinMeeting: { _ in perform("join") },
                onJoinAndStartRecording: { _ in perform("joinAndRecord") }
            )
        }

        private func makeMeeting() -> DetectedMeeting {
            DetectedMeeting(title: "Example", appName: "Example", bundleIdentifier: "example.app", calendarEvent: nil)
        }

        private func makePopup(_ meeting: DetectedMeeting) -> MeetingNotificationPopup {
            MeetingNotificationPopup(id: "example", meeting: meeting, title: "Example", subtitle: nil, body: "", isCalendarNotification: false)
        }

        private final class Availability {
            @Published var isStarting: Bool
            @Published var isFinalizing: Bool
            var isRecording = false
            var canNavigate: Bool { !isStarting && !isFinalizing }

            init(isFinalizing: Bool) {
                isStarting = !isFinalizing
                self.isFinalizing = isFinalizing
            }
        }
    }
#endif
