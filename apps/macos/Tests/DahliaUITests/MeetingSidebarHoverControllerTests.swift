import DahliaFoundation
@testable import DahliaDomain
@testable import DahliaUI
#if canImport(Testing)
    import Foundation
    import Testing
    @testable import Dahlia

    @MainActor
    struct MeetingSidebarHoverControllerTests {
        @Test
        func waitsSevenTenthsOfASecondBeforePresentation() async {
            let sleeper = MeetingHoverTestSleeper()
            let item = makeItem()
            let rowID = UUID()
            let controller = MeetingSidebarHoverController(
                sleep: sleeper.sleep,
                loadDescription: { _, _ in "Description" }
            )

            controller.hoverBegan(
                item: item,
                isActiveRecording: false,
                rowFrame: CGRect(x: 10, y: 20, width: 100, height: 30),
                rowID: rowID
            )

            #expect(controller.visibleItem == nil)
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            #expect(sleeper.requestedDuration == .milliseconds(700))

            sleeper.resume()
            #expect(await pollUntil { controller.visibleItem?.meetingId == item.meetingId })
            #expect(controller.visibleDescription == "Description")
        }

        @Test
        func hoverEndCancelsPendingPresentation() async {
            let sleeper = MeetingHoverTestSleeper()
            let item = makeItem()
            let rowID = UUID()
            let controller = MeetingSidebarHoverController(
                sleep: sleeper.sleep,
                loadDescription: { _, _ in "Description" }
            )

            controller.hoverBegan(item: item, isActiveRecording: false, rowFrame: .zero, rowID: rowID)
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            controller.hoverEnded(for: item.meetingId, rowID: rowID)
            sleeper.resume()
            #expect(await pollUntil { sleeper.didReturnFromSleep })

            #expect(controller.visibleItem == nil)
        }

        @Test
        func switchesImmediatelyAfterAnotherMeetingWasPresented() async {
            let sleeper = MeetingHoverTestSleeper()
            let firstItem = makeItem()
            let secondItem = makeItem()
            let controller = MeetingSidebarHoverController(
                sleep: sleeper.sleep,
                loadDescription: { _, _ in "Description" }
            )

            controller.hoverBegan(item: firstItem, isActiveRecording: false, rowFrame: .zero, rowID: UUID.v7())
            #expect(await pollUntil { sleeper.requestedDuration == .milliseconds(700) })
            sleeper.resume()
            #expect(await pollUntil { controller.visibleItem?.meetingId == firstItem.meetingId })

            controller.hoverBegan(item: secondItem, isActiveRecording: false, rowFrame: .zero, rowID: UUID.v7())

            #expect(controller.visibleItem?.meetingId == secondItem.meetingId)
            #expect(sleeper.sleepCallCount == 1)
        }

        @Test
        func immediateSwitchWindowAppliesAcrossMeetingAndProjectCardsAndExpires() async {
            let clock = MeetingHoverTestClock()
            let sleeper = MeetingHoverTestSleeper()
            let item = makeItem()
            let project = makeProject()
            let controller = MeetingSidebarHoverController(
                dismissalDelay: .zero,
                now: clock.now,
                sleep: sleeper.sleep,
                loadDescription: { _, _ in nil }
            )

            controller.hoverBegan(item: item, isActiveRecording: false, rowFrame: .zero, rowID: UUID.v7())
            #expect(await pollUntil { sleeper.sleepCallCount == 1 })
            sleeper.resume()
            #expect(await pollUntil { controller.visibleItem?.meetingId == item.meetingId })

            controller.projectHoverBegan(project: project, appearance: .default, isPinned: false, rowFrame: .zero)
            #expect(controller.visibleProject?.projectId == project.projectId)
            #expect(sleeper.sleepCallCount == 1)

            controller.projectRowHoverEnded(for: project.projectId)
            #expect(await pollUntil { controller.visibleProject == nil })
            clock.advance(by: .milliseconds(700))
            let nextItem = makeItem()
            let nextRowID = UUID.v7()
            controller.hoverBegan(item: nextItem, isActiveRecording: false, rowFrame: .zero, rowID: nextRowID)

            #expect(controller.visibleItem?.meetingId == nextItem.meetingId)
            #expect(sleeper.sleepCallCount == 1)

            controller.hoverEnded(for: nextItem.meetingId, rowID: nextRowID)
            #expect(await pollUntil { controller.visibleItem == nil })
            clock.advance(by: .milliseconds(701))
            controller.hoverBegan(item: makeItem(), isActiveRecording: false, rowFrame: .zero, rowID: UUID.v7())

            #expect(controller.visibleItem == nil)
            #expect(await pollUntil { sleeper.sleepCallCount == 2 })
            controller.dismissAll()
            sleeper.resume()
        }

        @Test
        func ignoresStaleDescriptionAfterMovingToAnotherMeeting() async {
            let loader = MeetingHoverTestDescriptionLoader()
            let firstItem = makeItem()
            let secondItem = makeItem()
            let firstRowID = UUID()
            let secondRowID = UUID()
            let controller = MeetingSidebarHoverController(
                displayDelay: .zero,
                loadDescription: loader.load
            )

            controller.hoverBegan(item: firstItem, isActiveRecording: false, rowFrame: .zero, rowID: firstRowID)
            #expect(await pollUntil { loader.requestedIDs.contains(firstItem.meetingId) })
            controller.hoverBegan(item: secondItem, isActiveRecording: true, rowFrame: .zero, rowID: secondRowID)
            #expect(await pollUntil { loader.requestedIDs.contains(secondItem.meetingId) })

            loader.resume(id: firstItem.meetingId, description: "Stale")
            await Task.yield()
            #expect(controller.visibleItem == nil)

            loader.resume(id: secondItem.meetingId, description: "Current")
            #expect(await pollUntil { controller.visibleItem?.meetingId == secondItem.meetingId })
            #expect(controller.visibleDescription == "Current")
            #expect(controller.visibleIsActiveRecording)
        }

        @Test
        func projectCardWaitsForDelayAndRemainsOpenWhileHovered() async {
            let sleeper = MeetingHoverTestSleeper()
            let project = makeProject()
            let controller = MeetingSidebarHoverController(
                dismissalDelay: .zero,
                sleep: sleeper.sleep,
                loadDescription: { _, _ in nil }
            )

            controller.projectHoverBegan(
                project: project,
                appearance: .default,
                isPinned: true,
                rowFrame: CGRect(x: 10, y: 20, width: 100, height: 30)
            )

            #expect(controller.visibleProject == nil)
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            #expect(sleeper.requestedDuration == .milliseconds(700))

            sleeper.resume()
            #expect(await pollUntil { controller.visibleProject?.projectId == project.projectId })
            #expect(controller.visibleProjectIsPinned)

            controller.projectRowHoverEnded(for: project.projectId)
            controller.projectCardHoverChanged(true)
            await Task.yield()
            #expect(controller.visibleProject?.projectId == project.projectId)

            controller.projectHoverBegan(
                project: project,
                appearance: .default,
                isPinned: true,
                rowFrame: .zero
            )
            controller.projectCardHoverChanged(false)
            await Task.yield()
            #expect(controller.visibleProject?.projectId == project.projectId)

            controller.projectCardHoverChanged(true)
            controller.projectRowHoverEnded(for: project.projectId)
            await Task.yield()
            #expect(controller.visibleProject?.projectId == project.projectId)

            controller.projectCardHoverChanged(false)
            #expect(await pollUntil { controller.visibleProject == nil })
        }

        @Test
        func eventCardWaitsForDelayAndRemainsOpenWhileHovered() async {
            let sleeper = MeetingHoverTestSleeper()
            let event = makeEvent()
            let controller = MeetingSidebarHoverController(
                dismissalDelay: .zero,
                sleep: sleeper.sleep,
                loadDescription: { _, _ in nil }
            )

            controller.eventHoverBegan(event: event, rowFrame: CGRect(x: 10, y: 20, width: 100, height: 30))

            #expect(controller.visibleEvent == nil)
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            #expect(sleeper.requestedDuration == .milliseconds(700))

            sleeper.resume()
            #expect(await pollUntil { controller.visibleEvent?.displayID == event.displayID })
            #expect(controller.visibleRowFrame == CGRect(x: 10, y: 20, width: 100, height: 30))

            controller.eventCardHoverChanged(true)
            controller.eventRowHoverEnded(for: event.displayID)
            #expect(controller.visibleEvent?.displayID == event.displayID)

            controller.eventCardHoverChanged(false)
            #expect(await pollUntil { controller.visibleEvent == nil })
        }

        @Test
        func eventRefreshDuringDelayUsesLatestDetailsWithoutRestartingDelay() async {
            let sleeper = MeetingHoverTestSleeper()
            let controller = MeetingSidebarHoverController(sleep: sleeper.sleep, loadDescription: { _, _ in nil })
            let original = makeEvent()
            let updated = makeEvent(title: "Updated", description: "New agenda", start: 1_800_000_600, link: "https://meet.google.com/new")

            controller.eventHoverBegan(event: original, rowFrame: .zero)
            #expect(await pollUntil { sleeper.sleepCallCount == 1 })
            controller.updateEvent(updated)
            #expect(controller.visibleEvent == nil)
            #expect(sleeper.sleepCallCount == 1)

            sleeper.resume()
            #expect(await pollUntil { controller.visibleEvent == updated })
        }

        @Test
        func visibleEventRefreshPreservesDismissalAndRejectsOldEventUpdates() async {
            let sleeper = MeetingHoverTestSleeper()
            let controller = MeetingSidebarHoverController(dismissalDelay: .zero, sleep: sleeper.sleep, loadDescription: { _, _ in nil })
            let original = makeEvent()
            let updated = makeEvent(title: "Updated", description: "New agenda", start: 1_800_000_600, link: "https://meet.google.com/new")
            controller.eventHoverBegan(event: original, rowFrame: .zero)
            #expect(await pollUntil { sleeper.sleepCallCount == 1 })
            sleeper.resume()
            #expect(await pollUntil { controller.visibleEvent == original })

            controller.updateEvent(updated)
            #expect(controller.visibleEvent == updated)
            let next = makeEvent(id: "next")
            controller.eventHoverBegan(event: next, rowFrame: .zero)
            controller.updateEvent(updated)
            #expect(controller.visibleEvent == next)

            controller.eventRowHoverEnded(for: next.displayID)
            controller.updateEvent(next)
            #expect(await pollUntil { controller.visibleEvent == nil })
        }

        @Test
        func disappearedEventCannotBeRevivedByRefreshOrPendingPresentation() async {
            let sleeper = MeetingHoverTestSleeper()
            let controller = MeetingSidebarHoverController(sleep: sleeper.sleep, loadDescription: { _, _ in nil })
            let event = makeEvent()
            controller.eventHoverBegan(event: event, rowFrame: .zero)
            #expect(await pollUntil { sleeper.sleepCallCount == 1 })
            controller.eventDisappeared(for: event.displayID)
            controller.updateEvent(event)
            sleeper.resume()
            #expect(await pollUntil { sleeper.didReturnFromSleep })
            #expect(controller.visibleEvent == nil)
        }

        @Test
        func hoveringAMeetingReplacesTheEventCardImmediately() async {
            let sleeper = MeetingHoverTestSleeper()
            let event = makeEvent()
            let item = makeItem()
            let controller = MeetingSidebarHoverController(
                sleep: sleeper.sleep,
                loadDescription: { _, _ in nil }
            )

            controller.eventHoverBegan(event: event, rowFrame: .zero)
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            sleeper.resume()
            #expect(await pollUntil { controller.visibleEvent != nil })

            controller.hoverBegan(item: item, isActiveRecording: false, rowFrame: .zero, rowID: UUID())

            #expect(controller.visibleEvent == nil)
            #expect(controller.visibleItem?.meetingId == item.meetingId)
            controller.eventRowHoverEnded(for: event.displayID)
            #expect(controller.visibleItem?.meetingId == item.meetingId)
        }

        @Test
        func meetingCardRemainsOpenWhileHoveredAndKeepsProjectAppearance() async {
            let sleeper = MeetingHoverTestSleeper()
            let item = makeItem()
            let rowID = UUID()
            let appearance = ProjectAppearance(icon: .code, color: .purple)
            let controller = MeetingSidebarHoverController(
                dismissalDelay: .zero,
                sleep: sleeper.sleep,
                loadDescription: { _, _ in "Description" }
            )

            controller.hoverBegan(
                item: item,
                isActiveRecording: false,
                projectAppearance: appearance,
                rowFrame: .zero,
                rowID: rowID
            )
            #expect(await pollUntil { sleeper.requestedDuration != nil })
            sleeper.resume()
            #expect(await pollUntil { controller.visibleItem?.meetingId == item.meetingId })
            #expect(controller.visibleMeetingProjectAppearance == appearance)

            controller.hoverEnded(for: item.meetingId, rowID: rowID)
            controller.meetingCardHoverChanged(true)
            await Task.yield()
            #expect(controller.visibleItem?.meetingId == item.meetingId)

            controller.hoverBegan(
                item: item,
                isActiveRecording: false,
                projectAppearance: appearance,
                rowFrame: .zero,
                rowID: rowID
            )
            controller.meetingCardHoverChanged(false)
            await Task.yield()
            #expect(controller.visibleItem?.meetingId == item.meetingId)

            controller.meetingCardHoverChanged(true)
            controller.hoverEnded(for: item.meetingId, rowID: rowID)
            await Task.yield()
            #expect(controller.visibleItem?.meetingId == item.meetingId)

            controller.meetingCardHoverChanged(false)
            #expect(await pollUntil { controller.visibleItem == nil })
        }

        @Test
        func duplicateMeetingRowCannotMoveOrDismissHoveredCard() async {
            let item = makeItem()
            let hoveredRowID = UUID()
            let duplicateRowID = UUID()
            let hoveredFrame = CGRect(x: 10, y: 20, width: 100, height: 30)
            let controller = MeetingSidebarHoverController(
                displayDelay: .zero,
                loadDescription: { _, _ in "Description" }
            )

            controller.hoverBegan(
                item: item,
                isActiveRecording: false,
                rowFrame: hoveredFrame,
                rowID: hoveredRowID
            )
            #expect(await pollUntil { controller.visibleItem?.meetingId == item.meetingId })

            controller.updateRowFrame(
                CGRect(x: 10, y: 200, width: 100, height: 30),
                for: item.meetingId,
                rowID: duplicateRowID
            )
            controller.meetingDisappeared(for: item.meetingId, rowID: duplicateRowID)

            #expect(controller.visibleRowFrame == hoveredFrame)
            #expect(controller.visibleItem?.meetingId == item.meetingId)
        }

        private func makeItem() -> MeetingSidebarItem {
            MeetingSidebarItem(
                meetingId: UUID.v7(),
                workspaceId: UUID.v7(),
                projectId: nil,
                projectName: nil,
                meetingName: "Meeting",
                status: .ready,
                duration: 90,
                createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                calendarEventTitle: nil
            )
        }

        private func makeEvent(
            id: String = "event-1",
            title: String = "Weekly sync",
            description: String = "",
            start: TimeInterval = 1_800_000_000,
            link: String = "https://zoom.us/j/1"
        ) -> CalendarEvent {
            CalendarEvent(
                id: id,
                calendarID: "calendar",
                calendarName: "Work",
                calendarColorHex: nil,
                platformId: id,
                title: title,
                description: description,
                icalUid: nil,
                startDate: Date(timeIntervalSince1970: start),
                endDate: Date(timeIntervalSince1970: start + 1800),
                isAllDay: false,
                conferenceURI: URL(string: link)
            )
        }

        private func makeProject() -> ProjectOverviewItem {
            ProjectOverviewItem(
                projectId: UUID.v7(),
                projectName: "Project",
                createdAt: .now,
                meetingCount: 3
            )
        }
    }

    @MainActor
    private final class MeetingHoverTestSleeper {
        private var continuation: CheckedContinuation<Void, Never>?
        private(set) var requestedDuration: Duration?
        private(set) var didReturnFromSleep = false
        private(set) var sleepCallCount = 0

        func sleep(for duration: Duration) async {
            sleepCallCount += 1
            requestedDuration = duration
            await withCheckedContinuation { continuation = $0 }
            didReturnFromSleep = true
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }
    }

    @MainActor
    private final class MeetingHoverTestClock {
        private var instant = ContinuousClock.now

        func now() -> ContinuousClock.Instant {
            instant
        }

        func advance(by duration: Duration) {
            instant += duration
        }
    }

    @MainActor
    private final class MeetingHoverTestDescriptionLoader {
        private var continuations: [UUID: CheckedContinuation<String?, Never>] = [:]
        private(set) var requestedIDs: [UUID] = []

        func load(meetingID: UUID, workspaceID _: UUID) async -> String? {
            requestedIDs.append(meetingID)
            return await withCheckedContinuation { continuations[meetingID] = $0 }
        }

        func resume(id: UUID, description: String?) {
            continuations.removeValue(forKey: id)?.resume(returning: description)
        }
    }
#endif
