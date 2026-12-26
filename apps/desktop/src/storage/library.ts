import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { sameOccurrence, type CalendarEntry, type Occurrence, type RecordingReservation } from "../contract/calendar";
import { calendarAttendees, readAttendees } from "../contract/calendar-attendees";
import type { Filter, LibraryRequests, Meeting, MeetingPage, Metadata, Project, SidebarOffsets } from "../contract/library";

import type { SearchWeights } from "../contract/search";
import { searchMeetings, type SearchOptions } from "./meeting-search";
import { searchTags } from "./search-facets";
import type { SearchIndex } from "./search-index";
import { organizeMeetings, projectMemberships, reviewMeetings } from "./meeting-selection";
import { readLabels, saveLabels } from "./meeting-labels";
import { deleteProject, readProjects, setProjectPin, writeProject } from "./projects";
import { projectActivity, projectMeetings, projectMonth } from "./project-meetings";

type SearchResult = LibraryRequests["search"]["response"];

export class Library {
  constructor(private db: Database, private workspace: string, private index: SearchIndex) {}

  recents() {
    const meetings = this.db.query<Meeting, [string]>(`SELECT m.id,m.title,m.created FROM recent_meetings r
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

  private pendingReservations = new Set<Occurrence>();

  async reserveAfterRefresh(slot:Occurrence, refresh:()=>Promise<CalendarEntry>) {
    this.pendingReservations.add(slot);
    try {
      const item=await refresh();
      if (this.pendingReservations.has(slot)) this.reserve(item,true);
    } finally {
      this.pendingReservations.delete(slot);
    }
  }

  cancelPendingReservation(slot:Occurrence) {
    for (const pending of this.pendingReservations) {
      if (sameOccurrence(slot,pending)) this.pendingReservations.delete(pending);
    }
  }

  reservations() {
    return this.db.query<RecordingReservation, []>("SELECT event,start,provider FROM auto_record ORDER BY start").all();
  }

  reserve({event,start,provider}:Occurrence & Pick<CalendarEntry,"provider">,enabled:boolean) {
    if (enabled) return this.db.run<[string,number|null,string]>("INSERT OR IGNORE INTO auto_record(event,start,provider) VALUES (?,?,?)",[event,start,provider ?? "mac"]).changes>0;
    if (provider) return this.db.run<[string,number,string]>("DELETE FROM auto_record WHERE event=? AND start=? AND provider=?",[event,start,provider]).changes>0;
    return this.db.run<[string,number]>("DELETE FROM auto_record WHERE event=? AND start=?",[event,start]).changes>0;
  }

  private eventDraft?:MeetingPage;
  private captureDraft?:MeetingPage;
  private readonly draftEvents = new WeakMap<MeetingPage,CalendarEntry>();

  stageEvent(page:MeetingPage, item?:CalendarEntry) {
    this.eventDraft = item ? page : undefined;
    if (item) this.draftEvents.set(page,item);
  }

  // Manual capture can finish after a different page has opened.
  holdCapture(page?:MeetingPage) { this.captureDraft=page; }

  stagedMeeting(item:Occurrence) {
    return [this.eventDraft,this.captureDraft].find(page=>{
      const entry=page && this.draftEvents.get(page);
      return entry && sameOccurrence(entry,item);
    });
  }

  draftEvent(page:MeetingPage) { return this.draftEvents.get(page); }

  eventParticipants(item:CalendarEntry) {
    return item.participantNames?.join("\n") ?? item.participants.replaceAll("、","\n");
  }

  linkedMeeting({event,start}:Occurrence) {
    return this.db.query<{meeting:InputId<"meeting">}, [string,number]>("SELECT meeting FROM calendar_links WHERE event=? AND start=?").get(event,start)?.meeting;
  }

  link(item:CalendarEntry, id?:string) {
    return this.db.transaction(()=>{
      const {event,series,start,end,url,title,participants} = item;
      const existing = this.linkedMeeting(item);
      if (existing) {
        if (id && existing !== id) throw new Error("この予定には別の会議が紐付いています。");
        return existing;
      }
      // A reservation or menu action may save the open draft before its first edit.
      const staged = id ? undefined : this.stagedMeeting(item);
      const meeting = id ?? staged?.id ?? crypto.randomUUID();
      if (!id) {
        this.db.run<[string,string,string,number]>("INSERT INTO meetings(id,workspace,title,created,note) VALUES (?,?,?,?,'')",
          [meeting,this.workspace,staged?.title === "" ? "新しいミーティング" : title || "予定",start]);
        this.organize({id:meeting,participants:this.eventParticipants(item)});
      }
      const attendees = item.attendees ? JSON.stringify(calendarAttendees(item.attendees)) : null;
      this.db.run<[string,string,string,number,number,string,string,string,string|null]>(`INSERT INTO calendar_links(meeting,event,series,start,end,url,title,participants,attendees)
        VALUES (?,?,?,?,?,?,?,?,?)`,[meeting,event,series,start,end,url,title,participants,attendees]);
      return meeting;
    })();
  }

  unlink(id:string) {
    if (this.eventDraft?.id===id) this.eventDraft=undefined;
    if (this.captureDraft?.id===id) this.captureDraft=undefined;
    this.db.run<[InputId<"meeting">]>("DELETE FROM calendar_links WHERE meeting=?",[id]);
  }

  attendees(id:string,{event,start}:Occurrence) {
    const row = this.db.query<{attendees:string|null}, [InputId<"meeting">,string,number,string]>(`SELECT c.attendees FROM calendar_links c
      JOIN meetings m ON m.id=c.meeting WHERE c.meeting=? AND c.event=? AND c.start=? AND m.workspace=?`).get(id,event,start,this.workspace);
    if (!row) throw new Error("予定が見つかりません。カレンダーを確認してください。");
    return row.attendees === null ? [] : readAttendees(row.attendees);
  }

  metadata(id: string): Metadata {
    const row = this.db.query<{favorite:number; trashed:number; participants:string; projectId:string|null}, [string,string]>(`SELECT i.favorite,i.trashed,i.participants,m.project_id AS projectId FROM meetings m LEFT JOIN meeting_info i ON i.meeting=m.id
        WHERE m.id=? AND m.workspace=?`).get(id,this.workspace);
    const link = this.db.query<{event:string; series:string; start:number; end:number; url:string; title:string; participants:string; attendees:string|null}, [InputId<"meeting">]>("SELECT event,series,start,end,url,title,participants,attendees FROM calendar_links WHERE meeting=?").get(id);
    let event;
    if (link) {
      const {attendees,...fields}=link;
      event={...fields,invited:attendees===null ? undefined : readAttendees(attendees).length};
    }
    return { favorite: !!row?.favorite, trashed: !!row?.trashed, participants: row?.participants ?? "", projectId: row?.projectId ?? null,
      event,
      labels:readLabels(this.db, id) };
  }

  projectMemberships(ids: string[]) {
    return projectMemberships(this.db, this.workspace, ids);
  }

  reviewMeetings(ids: string[]) {
    return reviewMeetings(this.db, this.workspace, ids);
  }

  organizeMeetings(request: LibraryRequests["organizeMeetings"]["params"]) {
    return organizeMeetings(this.db, this.workspace, request, fields => this.organize(fields));
  }

  organize({id, favorite, trashed, participants, expectedParticipants, projectId, expectedProjectId, labels}: LibraryRequests["organize"]["params"]) {
    if ([favorite, trashed].some(value => value !== undefined && typeof value !== "boolean") ||
      (participants !== undefined && typeof participants !== "string") ||
      (projectId != null && typeof projectId !== "string")) {
      throw new Error("会議情報を確認してください。");
    }
    this.db.transaction(() => {
      const existing = this.metadata(id);
      if (expectedParticipants !== undefined && expectedParticipants !== existing.participants) {
        throw new Error("会議情報が変更されました。再読み込みしてください。");
      }
      if (labels !== undefined) {
        if (existing.trashed || !this.db.query<{"1":number}, [string,string]>("SELECT 1 FROM meetings WHERE id=? AND workspace=?").get(id, this.workspace)) {
          throw new Error("会議が見つかりません。");
        }
        saveLabels(this.db, id, labels);
      }
      if (expectedProjectId !== undefined && expectedProjectId !== existing.projectId) throw new Error("所属が変更されました。再読み込みしてください。");
      this.db.run<[string,number,number,string]>(`INSERT INTO meeting_info VALUES (?,?,?,?) ON CONFLICT(meeting) DO UPDATE SET
        favorite=excluded.favorite,trashed=excluded.trashed,participants=excluded.participants`,
      [id, Number(favorite ?? existing.favorite), Number(trashed ?? existing.trashed), participants ?? existing.participants]);
      if (trashed) {
        this.db.run<[InputId<"meeting">]>("DELETE FROM image_jobs WHERE shot IN (SELECT id FROM screenshots WHERE meeting=?)",[id]);
        this.db.run<[InputId<"meeting">]>("UPDATE tasks SET status='cancelled',error='' WHERE meeting=? AND status='pending'",[id]);
        this.db.run<[InputId<"meeting">]>("DELETE FROM recording_deliveries WHERE recording IN (SELECT id FROM recordings WHERE meeting=?)",[id]);
      }
      if (projectId !== undefined && !this.db.run<[string|null,string,string]>(`UPDATE meetings SET project_id=?1 WHERE id=?2 AND workspace=?3
        AND (?1 IS NULL OR EXISTS(SELECT 1 FROM projects WHERE id=?1 AND workspace=?3))`, [projectId,id,this.workspace]).changes) {
        throw new Error("プロジェクトが見つかりません。");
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
