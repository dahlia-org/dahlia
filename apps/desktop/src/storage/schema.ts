import type { Database } from "bun:sqlite";
import library from "./schema/library.sql" with { type: "text" };
import chat from "./schema/chat.sql" with { type: "text" };
import tasks from "./schema/tasks.sql" with { type: "text" };
import homeContext from "./schema/home-context.sql" with { type: "text" };
import calendarBoundary from "./schema/calendar-boundary.sql" with { type: "text" };
import calendarEvents from "./schema/calendar-events.sql" with { type: "text" };
import personal from "./schema/personal-schedules.sql" with { type: "text" };
import automation from "./schema/automation.sql" with { type: "text" };
import search from "./schema/search.sql" with { type: "text" };
import { readAttendees } from "../contract/calendar-attendees";
import { searchableLabels } from "./meeting-labels";
import { createSearchTriggers } from "./search-schema";

const applicationId = 0x44484c41; // DHLA distinguishes this schema from prototype databases that also used v1.
const schemaVersion = 7;

export class PrototypeDatabaseError extends Error {}

export function migrate(db: Database) {
  // json_each would otherwise consume the stored value before a row decoder can check it.
  db.function("checked_attendees", (raw:string|null)=>{
    if (raw===null) return null;
    try { return JSON.stringify(readAttendees(raw)); } catch { return null; }
  });
  db.function("checked_tags", (raw:string|null)=>raw===null ? null : JSON.stringify(searchableLabels(raw).tags));
  const version = db.query<{user_version: number}, []>("PRAGMA user_version").get()!.user_version;
  const id = db.query<{application_id: number}, []>("PRAGMA application_id").get()!.application_id;
  if (id === applicationId && version === schemaVersion) return;
  if (id === applicationId && version >= 2 && version < schemaVersion) {
    db.transaction(()=>{
      if (version===2) db.exec(automation);
      if (version<4) db.exec(personal);
      if (version<5) db.exec(calendarEvents);
      if (version<6) db.exec(calendarBoundary);
      db.exec(homeContext);
      // Older builds expired receipts even while a scheduled task was on hold.
      if (version<5) db.exec(`INSERT INTO agent_events(id,agent,kind,received)
        SELECT id,agent,'run',created FROM tasks t WHERE status IN ('pending','running') AND runMode='automatic'
        AND NOT EXISTS (SELECT 1 FROM agent_events WHERE id=t.id)`);
      db.exec(`PRAGMA user_version=${schemaVersion}`);
    })();
    return;
  }
  if (id === applicationId && version > schemaVersion) throw new Error("このデータベースには新しいバージョンの Dahlia Bun が必要です。");
  if (id !== 0 || version !== 0 || db.query<{"1":number}, []>("SELECT 1 FROM sqlite_schema LIMIT 1").get()) {
    throw new PrototypeDatabaseError("Incompatible prototype database");
  }
  db.transaction(() => {
    db.exec(library);
    db.exec(chat);
    db.exec(tasks);
    db.exec(automation);
    db.exec(personal);
    db.exec(calendarEvents);
    db.exec(calendarBoundary);
    db.exec(homeContext);
    db.exec(search);
    installRecentTriggers(db);
    createSearchTriggers(db);
    db.run<[string]>("INSERT INTO workspaces(id,personal) VALUES (?,1)", [crypto.randomUUID()]);
    db.run('INSERT INTO search_revision(id,value,source) VALUES(1,0,0)');
    db.exec(`PRAGMA application_id=${applicationId};
      PRAGMA user_version=${schemaVersion}`);
  })();
}

function installRecentTriggers(db:Database) {
  for (const [source,target,key] of [
    ["meetings","meetings","new.id"], ["projects","projects","new.id"],
    ["meeting_info","meetings","new.meeting"], ["documents","meetings","new.meeting"],
    ["recordings","meetings","new.meeting"], ["screenshots","meetings","new.meeting"],
    ["transcripts","meetings","(SELECT meeting FROM recordings WHERE id=new.recording)"],
  ]) {
    for (const action of ["insert","update"]) {
      db.exec(`CREATE TRIGGER recent_${source}_${target}_${action} AFTER ${action} ON ${source}
        BEGIN INSERT INTO recent_${target}(id) SELECT id FROM ${target} WHERE id=${key}
          ON CONFLICT(id) DO UPDATE SET position=excluded.position; END`);
    }
  }
}
