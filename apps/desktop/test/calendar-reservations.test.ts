import { afterEach, expect, setSystemTime, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import type { CalendarEntry, RecordingReservation } from "../src/contract/calendar";
import type { CalendarProvider } from "../src/contract/calendar-selection";
import { Calendar } from "../src/main/calendar";
import { selectedEvents } from "../src/main/calendar-reader";
import { databaseName, Store } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";

afterEach(() => setSystemTime());

function scenario(fixture: LibraryFixture) {
  const { store } = fixture;
  const start = Date.now() + 120_000;
  const meeting = { event: "scheduled", series: "weekly", title: "朝会", participants: "", url: "", start, end: start + 900_000 };
  store.preferences.save({ ...store.preferences.read(), calendar: true, calendarSource: "both" });
  const calls: CalendarProvider[] = [];
  const started: string[] = [];
  const skipped: number[] = [];
  const sources = {
    mac: async (): Promise<CalendarEntry[]> => [meeting],
    google: async (): Promise<CalendarEntry[]> => [],
  };
  const calendar = new Calendar(store, (_, signal, provider) => {
    const scope = store.preferences.read();
    return selectedEvents({ ...scope, calendarSource: provider ?? scope.calendarSource }, {
      mac: async () => {
        calls.push("mac");
        return { entries: await sources.mac(), incomplete: false };
      },
      google: () => {
        calls.push("google");
        return sources.google();
      },
    }, signal);
  }, () => {}, () => true, entry => started.push(entry.event), () => skipped.push(Date.now()));
  const api = calendar.requests(() => {});
  const reserve = async () => {
    await api.autoRecord({ ...meeting, enabled: true });
    calls.length = 0;
  };
  return { store, start, meeting, sources, calls, started, skipped, calendar, api, reserve };
}

test.each(["record","cancel"])("a delayed enable cannot restore a reservation after %s", async action=>{
  using fixture = new LibraryFixture();
  const {store,meeting,api,sources,reserve}=scenario(fixture);
  const pending=Promise.withResolvers<CalendarEntry[]>();
  sources.mac=()=>pending.promise;
  const request=reserve();
  if (action==="record") store.beginRecording(store.library.link(meeting));
  else await api.autoRecord({...meeting,enabled:false});
  pending.resolve([meeting]);
  await request;
  expect(store.library.reservations()).toHaveLength(0);
  await reserve();
  expect(store.library.reservations()).toHaveLength(1);
});

test("a pre-start agenda still loading Google cannot authorize a deleted Mac occurrence", async () => {
  using fixture = new LibraryFixture();
  const { start, calendar, api, reserve, sources, calls, started, skipped, store } = scenario(fixture);
  await reserve();
  const pending = Promise.withResolvers<CalendarEntry[]>();
  sources.google = () => pending.promise;
  setSystemTime(start - 1000);
  const agenda = api.upcoming({ refresh: true });
  expect(calls).toEqual(["mac", "google"]);
  sources.mac = async () => [];
  setSystemTime(start + 8000);
  const due = calendar.remind();
  pending.resolve([]);
  await Promise.all([agenda, due]);
  expect(started).toEqual([]);
  expect(calls).toEqual(["mac", "google", "mac"]);
  expect(skipped).toHaveLength(1);
  expect(store.library.reservations()).toHaveLength(0);
});

test("pausing meeting notifications does not cancel automatic recording or fetch unrelated calendars",async()=>{
  using fixture = new LibraryFixture();
  const {store,reserve,calendar,start,calls,started} = scenario(fixture);
  await reserve();
  store.preferences.save({...store.preferences.read(),reminders:true,meetingDetection:false});
  setSystemTime(start+8000);
  await calendar.remind();
  expect(calls).toEqual(["mac"]);
  expect(started).toEqual(["scheduled"]);
});

test("a Mac reservation starts independently of slow Google reminders", async () => {
  using fixture = new LibraryFixture();
  const { start, calendar, reserve, sources, started, skipped, store } = scenario(fixture);
  await reserve();
  store.preferences.save({ ...store.preferences.read(), reminders: true });
  const pending = Promise.withResolvers<CalendarEntry[]>();
  sources.google = () => pending.promise;
  setSystemTime(start + 8000);
  const due = calendar.remind();
  await Bun.sleep(0);
  const beforeDeadline = [...started];
  setSystemTime(start + 62_000);
  pending.resolve([]);
  await due;
  expect(beforeDeadline).toEqual(["scheduled"]);
  expect(started).toEqual(beforeDeadline);
  expect(skipped).toEqual([]);
  expect(store.library.reservations()).toHaveLength(0);
});

test("v72 keeps both sources and only recognizes complete Google keys across restarts", () => {
  using fixture = new LibraryFixture();
  const google = `google:${"af".repeat(32)}`;
  const mac = `google:${"af".repeat(31)}xz`;
  fixture.store.close();
  const db = new Database(join(fixture.root, databaseName));
  try {
    db.exec("ALTER TABLE auto_record DROP COLUMN provider; PRAGMA user_version=72");
    db.run("INSERT INTO auto_record(event,start) VALUES (?,1),(?,2),('event',3)", [google, mac]);
  } finally { db.close(); }
  fixture.store = new Store(fixture.root);
  const expected: RecordingReservation[] = [
    { event: google, start: 1, provider: "google" },
    { event: mac, start: 2, provider: "mac" },
    { event: "event", start: 3, provider: "mac" },
  ];
  expect(fixture.store.library.reservations()).toEqual(expected);
  expect(fixture.reopen().library.reservations()).toEqual(expected);
});

test("simultaneous reservations refresh by source, not by occurrence or timer tick", async () => {
  using fixture = new LibraryFixture();
  const { start, calendar, reserve, meeting, api, sources, calls, started, skipped, store } = scenario(fixture);
  const cloud = { ...meeting, event: "cloud" };
  const other = { ...meeting, event: "other" };
  sources.google = async () => [cloud, other];
  await api.autoRecord({ ...cloud, enabled: true });
  await api.autoRecord({ ...other, enabled: true });
  await reserve();
  const pending = Promise.withResolvers<CalendarEntry[]>();
  sources.mac = () => pending.promise;
  setSystemTime(start);
  const due = calendar.remind();
  await calendar.remind();
  await Bun.sleep(0);
  expect(started.sort()).toEqual(["cloud", "other"]);
  expect(store.library.reservations()).toEqual([{ event: meeting.event, start, provider: "mac" }]);
  setSystemTime(start + 60_001);
  await calendar.remind();
  expect(skipped).toHaveLength(1);
  pending.resolve([meeting]);
  await due;
  expect(started).toHaveLength(2);
  expect(skipped).toHaveLength(1);
  expect(calls.sort()).toEqual(["google", "mac"]);
  expect(store.library.reservations()).toHaveLength(0);
});

for (const change of ["cancel", "calendar", "filter", "all-day", "ended", "late"] as const) {
  test(`rechecks before recording after a pending lookup: ${change}`, async () => {
    using fixture = new LibraryFixture();
    const { start, calendar, reserve, meeting, api, sources, started, skipped, store } = scenario(fixture);
    await reserve();
    const pending = Promise.withResolvers<CalendarEntry[]>();
    sources.mac = () => pending.promise;
    setSystemTime(start + 8000);
    const due = calendar.remind();
    const settings = store.preferences.read();
    if (change === "cancel") await api.autoRecord({ ...meeting, enabled: false });
    if (change === "calendar") store.preferences.save({ ...settings, calendarSource: "google" });
    if (change === "filter") store.preferences.save({ ...settings, includeOffline: false });
    if (change === "all-day") store.preferences.save({ ...settings, includeAllDay: true });
    if (change === "late") setSystemTime(start + 60_001);
    pending.resolve([{ ...meeting, allDay: change === "all-day", end: change === "ended" ? Date.now() : meeting.end }]);
    await due;
    expect(started).toEqual([]);
    expect(skipped).toHaveLength(change === "cancel" || change === "calendar" ? 0 : 1);
    expect(store.library.reservations()).toHaveLength(0);
  });
}
