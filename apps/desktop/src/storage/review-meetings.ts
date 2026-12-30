import type { Database } from "bun:sqlite";
import type { Task } from "../contract/tasks";
import { savedStructure } from "./summary-structure";
import { meetingShots } from "./image-analysis";
import { hasSummaryContent, summaryImagesVisible, summaryOnlyImages } from "./summary-links";
import type { ReviewState } from "./review-document";

export type ReviewMeeting = {id:string; title:string; created:number; summary:string};
type Candidate = {id:string; retry:boolean};
type Source = Pick<ReviewMeeting,"id"|"title"|"created"> & {revision:string; images?:ReadonlySet<string>};
const summaryLimit = 48000;

export function recentSummaries<T extends {id:string;version:string;summary:string}>(db:Database,rows:Iterable<T>,limit:number) {
  const selected=[];
  for (const {id,version,...item} of rows) {
    if (!hasSummaryContent(item.summary,()=>meetingShots(db,id),savedStructure(db,version))) continue;
    selected.push(item);
    if (selected.length===limit) break;
  }
  return selected;
}

export class ReviewMeetings {
  constructor(private db:Database, private workspace:string) {}

  requested(task:Task) {
    return !task.thread && !!this.db.query<{"1":number}, [string,string,string]>(`SELECT 1 FROM task_schedules link JOIN schedules s ON s.id=link.schedule
      JOIN agents a ON a.id=s.agent WHERE link.task=? AND s.agent=? AND a.workspace=? AND s.trigger='rollingReview'
      AND s.enabled=1 AND a.paused=0`).get(task.id, task.agent, this.workspace);
  }

  delivered(agent:string, task:string) {
    return !!this.db.query<{"1":number}, [string,string,string]>(`SELECT 1 FROM tasks t JOIN agents a ON t.agent=a.id
      WHERE a.workspace=? AND t.agent=? AND t.id=? AND t.thread IS NOT NULL`).get(this.workspace, agent, task);
  }

  discover(state:ReviewState, until:number) {
    const first = new Date(until);
    first.setDate(first.getDate() - 7);
    const since = state.checkpoint ?? first.getTime();
    if (since > until) throw new Error("前回の確認日時と Mac の時刻を確認してください。");
    const queued = new Set(state.waiting);
    const candidates:Candidate[] = [];
    const meetings = this.db.query<{id:string}, [string,number,number]>(`SELECT m.id FROM meetings m
      LEFT JOIN meeting_info info ON info.meeting=m.id WHERE m.workspace=? AND m.created>=? AND m.created<?
      AND coalesce(info.trashed,0)=0 ORDER BY m.created,m.rowid`);
    for (const {id} of meetings.iterate(this.workspace,since,until)) {
      if (!queued.has(id)) candidates.push({id,retry:false});
    }
    for (const id of state.waiting.slice(0,5)) candidates.push({id,retry:true});
    const unattempted = state.waiting.slice(5);
    const retryLater:string[] = [];
    const newlyWaiting:string[] = [];
    const sources = new Map<string,Source>();
    const pages = this.pages(candidates,retryLater,newlyWaiting,sources);
    const validate = () => this.validate(sources.values());
    return {pages,validate, next:():ReviewState => ({checkpoint:until, waiting:[...unattempted,...retryLater,...newlyWaiting]})};
  }

  private validate(sources:Iterable<Source>) {
    const current = this.db.query<{"1":number}, [string,string,string,number,string]>(`SELECT 1 FROM meetings m JOIN documents d ON d.meeting=m.id AND d.kind='summary'
      LEFT JOIN meeting_info info ON info.meeting=m.id WHERE m.workspace=? AND m.id=? AND m.title=? AND m.created=?
      AND coalesce(d.change_token,d.current)=? AND coalesce(info.trashed,0)=0 AND NOT EXISTS (
        SELECT 1 FROM recordings r WHERE r.meeting=m.id AND r.status='recording')`);
    for (const {id,title,created,revision,images} of sources) {
      if (!current.get(this.workspace,id,title,created,revision) || !summaryImagesVisible(images,()=>meetingShots(this.db,id))) {
        throw new Error("対象の会議が変更されました。再試行してください。");
      }
    }
  }

  private *pages(candidates:Candidate[], retryLater:string[], newlyWaiting:string[], sources:Map<string,Source>) {
    const read = this.db.query<ReviewMeeting & {active:number;revision:string;version:string|null}, [string,string]>(`SELECT m.id,m.title,m.created,coalesce(d.change_token,d.current) AS revision,
      v.id AS version,coalesce(v.body,'') AS summary, EXISTS(SELECT 1 FROM recordings r WHERE r.meeting=m.id AND r.status='recording') AS active
      FROM meetings m LEFT JOIN meeting_info info ON info.meeting=m.id
      LEFT JOIN documents d ON d.meeting=m.id AND d.kind='summary' LEFT JOIN document_versions v ON v.id=d.current
      WHERE m.workspace=? AND m.id=? AND coalesce(info.trashed,0)=0`);
    let page:ReviewMeeting[] = [];
    let length = 0;
    for (const {id,retry} of candidates) {
      const meeting = read.get(this.workspace,id);
      if (!meeting) continue;
      const images=summaryOnlyImages(meeting.summary,meeting.version ? savedStructure(this.db,meeting.version) : undefined);
      if (meeting.active || !summaryImagesVisible(images,()=>meetingShots(this.db,id))) {
        (retry ? retryLater : newlyWaiting).push(id);
        continue;
      }
      const {title,created,summary,revision} = meeting;
      for (let offset = 0; offset < summary.length;) {
        if (length >= summaryLimit || page.length >= 24 || length && length + summary.length > summaryLimit) {
          yield page;
          page = [];
          length = 0;
        }
        let end = Math.min(offset + summaryLimit,summary.length);
        if (end < summary.length && /[\uD800-\uDBFF]/.test(summary[end-1]!)) end--;
        sources.set(id,{id,title,created,revision,images});
        page.push({id,title,created,summary:summary.slice(offset,end)});
        length += end - offset;
        offset = end;
      }
    }
    if (page.length) yield page;
  }
}
