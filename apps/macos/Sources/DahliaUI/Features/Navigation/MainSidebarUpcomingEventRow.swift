import DahliaFoundation
import SwiftUI

package struct MainSidebarUpcomingEventRow: View {
    package let event: CalendarEvent
    package let now: Date
    package let isSelected: Bool
    package let canSelectEvent: Bool
    package let canStartRecording: Bool
    package let isAutoRecordingEnabled: Bool
    package let onSelect: () -> Void
    package let onJoin: () -> Void
    package let onOpenMeetingLink: () -> Void
    package let onSetAutoRecording: (Bool) -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled
    @Environment(\.openURL) private var openURL
    @Environment(DahliaWindowHeaderHelpTimeline.self) private var helpTimeline: DahliaWindowHeaderHelpTimeline?
    @Environment(DahliaWindowHeaderHelpController.self) private var helpController
    @Environment(MeetingSidebarHoverController.self) private var hoverController
    @State private var isHovered = false
    @State private var isJoinHovered = false
    @State private var isOptionsHovered = false
    @State private var optionsHelpID = UUID()
    @State private var optionsFrame: CGRect = .zero
    /// Kept outside SwiftUI state so recording it never re-renders the row.
    @State private var rowFrameBox = EventRowFrame()
    @FocusState private var focusedControl: Control?

    private enum Control: Hashable {
        case event, join, options
    }

    private var showsActions: Bool { isHovered || focusedControl != nil || isVoiceOverEnabled }

    package var body: some View {
        ZStack {
            // Leave Join and options in front of a full-row native selection control.
            Button(action: onSelect) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canSelectEvent)
            .focused($focusedControl, equals: .event)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Group {
                        if isAutoRecordingEnabled {
                            Image(systemName: "timer")
                        } else {
                            RoundedRectangle(cornerRadius: 2)
                                .frame(width: 8, height: 8)
                        }
                    }
                    .foregroundStyle(event.calendarColorHex.map(Color.init(hex:)) ?? Color.accentColor)
                    .frame(width: 12)
                    .opacity(event.isAttending ? 1 : 0.45)
                    .accessibilityHidden(true)

                    MeetingTitleMarquee(
                        isHovered: isHovered,
                        title: Text(CalendarEventTitle.attributed(event.title, for: event))
                    )
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(.rect)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                ZStack(alignment: .trailing) {
                    Text(timeText)
                        .font(.dahliaSecondary)
                        .monospacedDigit()
                        .foregroundStyle(DahliaDesign.sidebarSecondaryTextColor)
                        .lineLimit(1)
                        .opacity(showsActions ? 0 : 1)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)

                    HStack(spacing: 4) {
                        if event.conferenceURI != nil {
                            Button(action: canStartRecording ? onJoin : onOpenMeetingLink) {
                                Text(L10n.join)
                                    .padding(.horizontal, 6)
                                    .frame(height: 24)
                                    .foregroundStyle(isJoinHovered
                                        ? DahliaDesign.sidebarPrimaryTextColor
                                        : DahliaDesign.sidebarSecondaryTextColor)
                                    .background(
                                        isJoinHovered ? DahliaDesign.sidebarHighlightColor : .clear,
                                        in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                                    )
                                    .contentShape(.rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius))
                            }
                            .buttonStyle(.plain)
                            .focused($focusedControl, equals: .join)
                            .onHover { isJoinHovered = $0 }
                            .help(canStartRecording ? L10n.joinAndStartRecording : L10n.join)
                            .accessibilityLabel(canStartRecording ? L10n.joinAndStartRecording : L10n.join)
                        }

                        Menu {
                            CalendarEventMenuContent(
                                event: event,
                                canJoinAndRecord: event.conferenceURI != nil && canStartRecording,
                                canJoin: event.conferenceURI != nil,
                                canShowInCalendar: event.url != nil,
                                isAutoRecordingEnabled: isAutoRecordingEnabled,
                                onJoinAndRecord: onJoin,
                                onJoin: onOpenMeetingLink,
                                onShowInCalendar: { if let url = event.url { openURL(url) } },
                                onSetAutoRecording: onSetAutoRecording
                            )
                        } label: {
                            Label(L10n.calendarEventOptions, systemImage: "ellipsis")
                                .labelStyle(.iconOnly)
                                .frame(width: 24, height: 24)
                                .foregroundStyle(isOptionsHovered ? DahliaDesign.sidebarPrimaryTextColor : DahliaDesign.sidebarSecondaryTextColor)
                                .background(
                                    isOptionsHovered ? DahliaDesign.sidebarHighlightColor : .clear,
                                    in: .rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius)
                                )
                                .contentShape(.rect(cornerRadius: DahliaDesign.Highlight.compactCornerRadius))
                        }
                        .focused($focusedControl, equals: .options)
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { optionsFrame = $0 }
                        .onHover(perform: updateOptionsHover)
                        .onDisappear { helpController.hoverEnded(for: optionsHelpID) }
                        .accessibilityHint(L10n.menuBarEventDetails)
                    }
                    .opacity(showsActions ? 1 : 0)
                    .allowsHitTesting(showsActions)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .modifier(SidebarNavigationRowModifier(isSelected: isSelected))
        .background {
            // Only the hovered row tracks its frame for the hover card.
            if isHovered {
                Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    rowFrameBox.value = frame
                    hoverController.updateEventRowFrame(frame, for: event.displayID)
                }
            }
        }
        .onHover(perform: updateHoverState)
        .onChange(of: event) { _, event in hoverController.updateEvent(event) }
        .onDisappear { hoverController.eventDisappeared(for: event.displayID) }
        .accessibilityElement(children: .contain)
    }

    private func updateHoverState(_ isHovered: Bool) {
        self.isHovered = isHovered
        if isHovered {
            hoverController.eventHoverBegan(event: event, rowFrame: rowFrameBox.value)
        } else {
            hoverController.eventRowHoverEnded(for: event.displayID)
        }
    }

    private func updateOptionsHover(_ isHovered: Bool) {
        isOptionsHovered = isHovered
        if isHovered {
            helpController.hoverBegan(
                timeline: helpTimeline,
                for: optionsHelpID,
                label: L10n.menuBarEventDetails,
                shortcut: nil,
                buttonFrame: optionsFrame
            )
        } else {
            helpController.hoverEnded(for: optionsHelpID)
        }
    }

    private var accessibilityLabel: String {
        let autoRecording = isAutoRecordingEnabled ? ", \(L10n.calendarAutoRecordingScheduled)" : ""
        return "\(event.resolvedMeetingTitle), \(timeText)\(autoRecording)"
    }

    /// The day, relative to `now`, for any event not today, then the time ("All day" for all-day events).
    private var timeText: String {
        let calendar = Calendar.autoupdatingCurrent
        let start = event.startDate.formatted(date: .omitted, time: .shortened)
        // An event still in progress from an earlier day counts as today's, not as a past date.
        let day = max(event.startDate, calendar.startOfDay(for: now))
        let isToday = calendar.isDate(day, inSameDayAs: now)
        let time = if event.isAllDay {
            L10n.calendarAllDay
        } else if isToday {
            "\(start)–\(event.endDate.formatted(date: .omitted, time: .shortened))"
        } else {
            start
        }
        if isToday { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(day, inSameDayAs: tomorrow) {
            return "\(L10n.tomorrow) \(time)"
        }
        return "\(day.formatted(.dateTime.month(.defaultDigits).day())) \(time)"
    }

    package init(
        event: CalendarEvent,
        now: Date,
        isSelected: Bool,
        canSelectEvent: Bool,
        canStartRecording: Bool,
        isAutoRecordingEnabled: Bool,
        onSelect: @escaping () -> Void,
        onJoin: @escaping () -> Void,
        onOpenMeetingLink: @escaping () -> Void,
        onSetAutoRecording: @escaping (Bool) -> Void
    ) {
        self.event = event
        self.now = now
        self.isSelected = isSelected
        self.canSelectEvent = canSelectEvent
        self.canStartRecording = canStartRecording
        self.isAutoRecordingEnabled = isAutoRecordingEnabled
        self.onSelect = onSelect
        self.onJoin = onJoin
        self.onOpenMeetingLink = onOpenMeetingLink
        self.onSetAutoRecording = onSetAutoRecording
    }
}

@MainActor
private final class EventRowFrame {
    package var value = CGRect.zero
}
