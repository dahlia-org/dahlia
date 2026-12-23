import type { CalendarEntry, CalendarFilter } from "../contract/calendar";
import { conferenceURL } from "../platform/conference";

export function visible(item: CalendarEntry, filter: CalendarFilter) {
  return (!item.allDay || filter.includeAllDay) && (!item.away || filter.includeAway)
    && (item.hasGuests || filter.includeSolo) && (conferenceURL(item.url) || filter.includeOffline)
    && (item.response !== "declined" || filter.includeDeclined)
    && (item.response !== "unconfirmed" && item.response !== "tentative" && item.response !== "unknown" || filter.includeUnconfirmed);
}
