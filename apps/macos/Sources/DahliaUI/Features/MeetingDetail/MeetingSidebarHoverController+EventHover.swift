import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

package extension MeetingSidebarHoverController {
    func eventHoverBegan(event: CalendarEvent, rowFrame: CGRect) {
        hoveredEvent = event
        meetingHoverSources.remove(.row)
        projectHoverSources.remove(.row)
        eventHoverSources.insert(.row)
        if hoveredEventID == event.displayID,
           visibleEvent?.displayID == event.displayID {
            dismissalTask?.cancel()
            dismissalTask = nil
            hoveredRowFrame = rowFrame
            visibleEvent = event
            visibleRowFrame = rowFrame
            return
        }

        hoveredMeetingID = nil
        hoveredMeetingRowID = nil
        hoveredProjectID = nil
        hoveredEventID = event.displayID
        hoveredRowFrame = rowFrame
        dismissalTask?.cancel()
        presentationTask?.cancel()
        let presentsImmediately = shouldPresentImmediately()
        dismissVisibleCard()

        if presentsImmediately {
            visibleEvent = event
            visibleRowFrame = rowFrame
            return
        }

        let displayDelay = displayDelay
        let sleep = sleep
        let eventID = event.displayID
        presentationTask = Task { [weak self] in
            do {
                try await sleep(displayDelay)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  let self,
                  hoveredEventID == eventID,
                  let event = hoveredEvent,
                  event.displayID == eventID else { return }
            visibleEvent = event
            visibleRowFrame = hoveredRowFrame
            presentationTask = nil
        }
    }

    func updateEvent(_ event: CalendarEvent) {
        guard hoveredEventID == event.displayID else { return }
        hoveredEvent = event
        if visibleEvent?.displayID == event.displayID {
            visibleEvent = event
        }
    }

    func updateEventRowFrame(_ rowFrame: CGRect, for eventID: String) {
        guard hoveredEventID == eventID else { return }
        hoveredRowFrame = rowFrame
        if visibleEvent?.displayID == eventID {
            visibleRowFrame = rowFrame
        }
    }

    func eventRowHoverEnded(for eventID: String) {
        guard hoveredEventID == eventID else { return }
        eventHoverSources.remove(.row)
        guard visibleEvent?.displayID == eventID else {
            dismissAll()
            return
        }
        scheduleEventDismissal(for: eventID)
    }

    func eventDisappeared(for eventID: String) {
        guard hoveredEventID == eventID else { return }
        dismissAll()
    }

    func eventCardHoverChanged(_ isHovered: Bool) {
        if isHovered {
            eventHoverSources.insert(.card)
            dismissalTask?.cancel()
            dismissalTask = nil
        } else {
            eventHoverSources.remove(.card)
            if let eventID = hoveredEventID {
                scheduleEventDismissal(for: eventID)
            }
        }
    }

}
