import type { Database } from "bun:sqlite";
import type { CalendarEntry, EventInfo, Occurrence, RecordingReservation } from "../contract/calendar";
import { calendarAttendees, readAttendees } from "../contract/calendar-attendees";
import type { Filter, LibraryRequests, Meeting, Metadata, Project, SidebarOffsets } from "../contract/library";

import type { SearchWeights } from "../contract/search";
import { searchMeetings, type SearchOptions } from "./meeting-search";
import { searchTags } from "./search-facets";
import type { SearchIndex } from "./search-index";
import { organizeMeetings, reviewMeetings } from "./meeting-selection";
import { readLabels, saveLabels } from "./meeting-labels";
import { deleteProject, readProjects, setProjectPin, writeProject } from "./projects";
import { projectActivity, projectMeetings, projectMonth } from "./project-meetings";

type SearchResult = LibraryRequests["search"]["response"];

export class Library {
  constructor(private db: Database, private workspace: string, private index: SearchIndex) {}

  recents() {
    const meetings = this.db.query<Meeting,[string]>(`SELECT m.id,m.title,m.created FROM recent_meetings r
      JOIN meetings m ON m.id=r.id LEFT JOIN meeting_info i ON m.id=i.meeting
      WHERE m.workspace=? AND coalesce(i.trashed,0)=0 ORDER BY r.position DESC LIMIT 5`).all(this.workspace);
    return {meetings, projects: readProjects(this.db, this.workspace, true)};
  }

  projects() {
    return readProjects(this.db, this.workspace);
  }

  searchTags(input: LibraryRequests["searchTags"]["params"], signal?: AbortSignal) {
    return searchTags(this.db, this.workspace, input, signal);
  }

  project(input: LibraryRequests["project"]["params"]) {
    return writeProject(this.db, this.workspace, input);
  }

  removeProject(id: string, expected?: Project) {
    deleteProject(this.db, this.workspace, id, expected);
  }

  pinProject(input: LibraryRequests["pinProject"]["params"]) {
    setProjectPin(this.db, this.workspace, input);
  }

  projectActivity() {
    return projectActivity(this.db, this.workspace);
  }

  projectMeetings(input: LibraryRequests["projectMeetings"]["params"]) {
    return projectMeetings(this.db, this.workspace, input);
  }

  projectMonth(input: LibraryRequests["projectMonth"]["params"]) {
    return projectMonth(this.db, this.workspace, input);
  }

  reservations() {
    return this.db.query<RecordingReservation,[]>("SELECT event,start,provider FROM auto_record ORDER BY start").all();
  }

  reserve({event,start,provider}:Occurrence & Pick<CalendarEntry,"provider">,enabled:boolean) {
    if (enabled) return this.db.run("INSERT OR IGNORE INTO auto_record(event,start,provider) VALUES (?,?,?)",[event,start,provider ?? "mac"]).changes>0;
    if (provider) return this.db.run("DELETE FROM auto_record WHERE event=? AND start=? AND provider=?",[event,start,provider]).changes>0;
    return this.db.run("DELETE FROM auto_record WHERE event=? AND start=?",[event,start]).changes>0;
  }

  link(item:CalendarEntry, id?:string) {
    return this.db.transaction(()=>{
      const {event,series,start,end,url,title,participants} = item;
      const existing = this.db.query<{meeting:string},[string,number]>(
        "SELECT meeting FROM calendar_links WHERE event=? AND start=?").get(event,start);
      if (existing) {
        if (id && existing.meeting !== id) throw new Error("この予定には別の会議が紐付いています。");
        return existing.meeting;
      }
      const meeting = id ?? crypto.randomUUID();
      if (!id) {
        this.db.run("INSERT INTO meetings(id,workspace,title,created,note) VALUES (?,?,?,?,'')",
          [meeting,this.workspace,title || "予定",start]);
        this.organize({id:meeting,participants:item.participantNames?.join("\n") ?? participants.replaceAll("、","\n")});
      }
      const attendees = item.attendees ? JSON.stringify(calendarAttendees(item.attendees)) : null;
      this.db.run(`INSERT INTO calendar_links(meeting,event,series,start,end,url,title,participants,attendees)
        VALUES (?,?,?,?,?,?,?,?,?)`,[meeting,event,series,start,end,url,title,participants,attendees]);
      return meeting;
    })();
  }

  unlink(id:string) {
    this.db.run("DELETE FROM calendar_links WHERE meeting=?",[id]);
  }

  attendees(id:string,{event,start}:Occurrence) {
    const row = this.db.query<{attendees:string|null},[string,string,number,string]>(`SELECT c.attendees FROM calendar_links c
      JOIN meetings m ON m.id=c.meeting WHERE c.meeting=? AND c.event=? AND c.start=? AND m.workspace=?`).get(id,event,start,this.workspace);
    if (!row) throw new Error("予定が見つかりません。カレンダーを確認してください。");
    return row.attendees === null ? [] : readAttendees(row.attendees);
  }

  metadata(id: string): Metadata {
    const row = this.db.query<{favorite:number; trashed:number; participants:string}, [string]>(
      "SELECT favorite,trashed,participants FROM meeting_info WHERE meeting=?").get(id);
    const projects = this.db.query<{project:string}, [string]>(
      "SELECT project FROM meeting_projects WHERE meeting=?").all(id).map(item => item.project);
    const event = this.db.query<EventInfo & {invited:number|null}, [string]>(
      "SELECT event,series,start,end,url,title,participants,json_array_length(attendees) invited FROM calendar_links WHERE meeting=?").get(id);
    return { favorite: !!row?.favorite, trashed: !!row?.trashed, participants: row?.participants ?? "", projects,
      event: event ? {...event,invited:event.invited ?? undefined} : undefined,
      labels:readLabels(this.db, id) };
  }

  reviewMeetings(ids: string[]) {
    return reviewMeetings(this.db, this.workspace, ids);
  }

  organizeMeetings(request: LibraryRequests["organizeMeetings"]["params"]) {
    return organizeMeetings(this.db, this.workspace, request, fields => this.organize(fields));
  }

  organize({id, favorite, trashed, participants, expectedParticipants, projects, expectedProjects, labels}: LibraryRequests["organize"]["params"]) {
    if ([favorite, trashed].some(value => value !== undefined && typeof value !== "boolean") ||
      (participants !== undefined && typeof participants !== "string") ||
      (projects !== undefined && (!Array.isArray(projects) || projects.some(key => typeof key !== "string")))) {
      throw new Error("会議情報を確認してください。");
    }
    this.db.transaction(() => {
      const existing = this.metadata(id);
      if (expectedParticipants !== undefined && expectedParticipants !== existing.participants) {
        throw new Error("会議情報が変更されました。再読み込みしてください。");
      }
      if (labels !== undefined) {
        if (existing.trashed || !this.db.query("SELECT 1 FROM meetings WHERE id=? AND workspace=?").get(id, this.workspace)) {
          throw new Error("会議が見つかりません。");
        }
        saveLabels(this.db, id, labels);
      }
      if (expectedProjects !== undefined && (!Array.isArray(expectedProjects) || expectedProjects.length !== existing.projects.length ||
          existing.projects.some(project => !expectedProjects.includes(project)))) throw new Error("所属が変更されました。再読み込みしてください。");
      this.db.run(`INSERT INTO meeting_info VALUES (?,?,?,?) ON CONFLICT(meeting) DO UPDATE SET
        favorite=excluded.favorite,trashed=excluded.trashed,participants=excluded.participants`,
      [id, Number(favorite ?? existing.favorite), Number(trashed ?? existing.trashed), participants ?? existing.participants]);
      if (trashed) {
        this.db.run("DELETE FROM image_jobs WHERE shot IN (SELECT id FROM screenshots WHERE meeting=?)",[id]);
        this.db.run("UPDATE tasks SET status='cancelled',error='' WHERE meeting=? AND status='pending'",[id]);
        this.db.run("DELETE FROM recording_deliveries WHERE recording IN (SELECT id FROM recordings WHERE meeting=?)",[id]);
      }
      if (projects) {
        this.db.run("DELETE FROM meeting_projects WHERE meeting=?", [id]);
        for (const project of new Set(projects)) {
          if (!this.db.run("INSERT INTO meeting_projects SELECT ?,id FROM projects WHERE id=? AND workspace=?",
            [id, project, this.workspace]).changes) throw new Error("プロジェクトが見つかりません。");
        }
      }
    })();
  }

  search(filter: Filter, scope: "all" | "published" = "all", options: SearchOptions = {}): SearchResult {
    const scan = searchMeetings(this.db, this.workspace, filter, scope, options);
    let page = scan.next();
    while (!page.done) page = scan.next();
    return page.value;
  }

  async searchInteractive(filter: Filter, weights?: SearchWeights, signal?: AbortSignal, sidebar?: SidebarOffsets) {
    const words = await this.index.query(filter.query, "all", signal);
    return this.scan(searchMeetings(this.db, this.workspace, filter, "all", {}, weights, sidebar, words), signal);
  }

  async searchPublished(filter: Filter, options: SearchOptions, signal: AbortSignal) {
    const words = options.simple ? undefined : await this.index.query(filter.query, "published", signal);
    return this.scan(searchMeetings(this.db, this.workspace, {...filter, trash:false}, "published", options, undefined, undefined, words), signal);
  }

  private async scan(scan: ReturnType<typeof searchMeetings>, signal?: AbortSignal): Promise<SearchResult> {
    signal?.throwIfAborted();
    let page = scan.next();
    while (!page.done) {
      await Bun.sleep(0);
      signal?.throwIfAborted();
      page = scan.next();
    }
    return page.value;
  }

}
