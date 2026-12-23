import { sameOccurrence, type CalendarLoad, type EventInfo, type RecordingReservation } from "../contract/calendar";
import { includesCalendar, sameCalendarScope, type CalendarProvider, type CalendarScope } from "../contract/calendar-selection";
import type { Store } from "../storage/store";
import { visible } from "./calendar-visibility";

type ReadSource = (provider: CalendarProvider, signal: AbortSignal) => Promise<CalendarLoad>;
const startWindow = 60_000;

export class CalendarReservations {
  private checking = new Set<string>();
  private controller = new AbortController();

  constructor(private store: Pick<Store,"library"|"preferences">, private read: ReadSource, private record?: (item: EventInfo) => void, private skipped?: () => void) {}

  invalidate() {
    this.controller.abort();
    this.controller = new AbortController();
    this.checking = new Set();
  }

  async check(scope: CalendarScope) {
    const now = Date.now();
    const pending = this.checking;
    const checks = new Map<CalendarProvider, RecordingReservation[]>();
    for (const slot of this.store.library.reservations()) {
      if (slot.start > now) continue;
      if (!includesCalendar(scope.calendarSource, slot.provider) || (pending.has(key(slot)) && now - slot.start > startWindow)) {
        if (this.store.library.reserve(slot, false)) this.skipped?.();
        continue;
      }
      if (pending.has(key(slot))) continue;
      pending.add(key(slot));
      const group = checks.get(slot.provider) ?? [];
      group.push(slot);
      checks.set(slot.provider, group);
    }
    const signal = this.controller.signal;
    const results = await Promise.allSettled(Array.from(checks, async ([provider, slots]) => {
      try {
        await this.recheck(scope, provider, slots, signal);
      } finally {
        for (const slot of slots) pending.delete(key(slot));
      }
    }));
    for (const result of results) if (result.status === "rejected") throw result.reason;
  }

  private async recheck(scope: CalendarScope, provider: CalendarProvider, slots: RecordingReservation[], signal: AbortSignal) {
    let page: CalendarLoad;
    try {
      page = await this.read(provider, signal);
    } catch (error) {
      if (signal.aborted) return;
      this.apply(scope, slots, { entries: [], missing: [provider] });
      throw error;
    }
    if (!signal.aborted) this.apply(scope, slots, page);
  }

  private apply(scope: CalendarScope, slots: RecordingReservation[], page: CalendarLoad) {
    for (const slot of slots) {
      const current = this.store.preferences.read();
      if (!sameCalendarScope(scope, current)) return;
      const now = Date.now();
      if (now < slot.start) continue;
      const event = page.entries.find(item => sameOccurrence(item, slot) && (item.provider ?? slot.provider) === slot.provider);
      const expired = now - slot.start > startWindow;
      if (!event && !expired && page.missing.includes(slot.provider)) continue;
      if (!this.store.library.reserve(slot, false)) continue;
      if (!event || expired || event.end <= now || event.allDay || !visible(event, current) || !this.record) {
        this.skipped?.();
        continue;
      }
      try { this.record(event); } catch { this.skipped?.(); }
    }
  }
}

function key({ provider, event, start }: RecordingReservation) {
  return `${provider}:${start}:${event}`;
}
