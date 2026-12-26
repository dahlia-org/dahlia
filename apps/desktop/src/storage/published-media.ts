import type { InputId } from "../contract/ids";
import { searchableLabels } from "./meeting-labels";
import type { Database } from "bun:sqlite";
import { readCrop } from "./image-analysis";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";
import { searchTerms } from "../contract/search";
import type { SearchIndex } from "./search-index";
import { matchImage } from "./sidebar-search";
import { RankedPage } from "./search-ranking";
import { isMeetingVisible } from "./meeting-selection";

type ImageFilter = {
  project?:string; meeting?:string; shot?:string;
  from?:number; until?:number; elapsedFrom?:number; elapsedUntil?:number; limit:number; offset:number;
};
type ImageRow = {
  id:string; meeting:string; title:string; created:number; elapsed:number|null; caption:string; recognized:string; crop:string|null; position:number;
};
type MeetingRow = {
  description:string|null; tags:string|null;
  id:string; title:string; created:number; active:number; processing:number; segments:number; summary:number; series:string|null; calendar:string|null;
};

function publicMeeting(row:MeetingRow) {
  const status = row.processing ? "PROCESSING_TRANSCRIPT" : row.active || row.segments ? "READY" : "TRANSCRIPT_NOT_FOUND";
  const labels = row.tags === null ? undefined : searchableLabels(row.tags,row.description ?? "");
  return {id:row.id,meeting_id:row.id,title:row.title,name:row.title,status,created:row.created,created_at:new Date(row.created).toISOString(),
    description:labels?.description ?? "",tags:labels?.tags ?? [],
    is_recording:!!row.active,has_summary:!!row.summary,transcript_segment_count:row.segments,
    ical_uid:row.series ?? undefined,calendar_title:row.calendar ?? undefined};
}

export class PublishedMedia {
  constructor(private db: Database, private workspace: string, private index: SearchIndex) {}

  requireVisibleMeeting(id:string) {
    if (!isMeetingVisible(this.db,this.workspace,id)) throw new Error("Unavailable meeting");
    return id;
  }

  findMeeting(id:string) {
    return this.visibleMeetings([id])[0];
  }

  meetings(ids:string[]) {
    const rows = this.visibleMeetings(ids);
    if (rows.length !== ids.length) throw new Error("Unavailable meeting");
    return rows;
  }

  private visibleMeetings(ids:string[]) {
    if (!ids.length) return [];
    return this.db.query<MeetingRow, [string,string]>(`
      SELECT m.id,m.title,m.created,c.series,c.title calendar,l.description,l.tags,
        EXISTS(SELECT 1 FROM recordings WHERE meeting=m.id AND status='recording' AND ended IS NULL) active,
        EXISTS(SELECT 1 FROM recordings r JOIN transcription_attempts a ON a.recording=r.id
          WHERE r.meeting=m.id AND a.status='running') processing,
        EXISTS(SELECT 1 FROM documents WHERE meeting=m.id AND kind='summary' AND current IS NOT NULL) summary,
        (SELECT count(*) FROM recordings r JOIN transcripts t ON t.recording=r.id
          JOIN transcript_segments s ON s.revision=t.current_revision WHERE r.meeting=m.id) segments
      FROM json_each(?) selection CROSS JOIN meetings m ON m.id=selection.value
      LEFT JOIN meeting_info i ON i.meeting=m.id LEFT JOIN calendar_links c ON c.meeting=m.id
      LEFT JOIN meeting_labels l ON l.meeting=m.id
      WHERE m.workspace=? AND coalesce(i.trashed,0)=0 ORDER BY selection.key`).all(JSON.stringify(ids),this.workspace).map(publicMeeting);
  }

  private rows(filter: ImageFilter, full: boolean, after?: ImageRow) {
    const {project="",meeting="",shot="",from=null,until=null,elapsedFrom=null,elapsedUntil=null,limit,offset}=filter;
    return this.db.query<ImageRow, [string,string,InputId<"meeting">,string,number|null,number|null,number|null,number|null,number,number,number,number,number]>(`
      SELECT s.rowid position,s.id,s.meeting,m.title,s.created,coalesce(a.caption,'') caption,e.crop,
        CASE WHEN ?9 THEN coalesce(e.recognized_text,'') ELSE substr(coalesce(e.recognized_text,''),1,320) END recognized,
        CASE WHEN s.offset_ms IS NOT NULL THEN s.offset_ms/1000.0+
          (coalesce(r.started,r.created)-(SELECT min(coalesce(started,created)) FROM recordings WHERE meeting=s.meeting))/1000.0 END elapsed
      FROM screenshots s CROSS JOIN meetings m ON m.id=s.meeting LEFT JOIN meeting_info i ON i.meeting=m.id
        LEFT JOIN recordings r ON r.id=s.recording LEFT JOIN shot_info a ON a.shot=s.id LEFT JOIN shot_edits e ON e.shot=s.id
      WHERE m.workspace=?1 AND coalesce(i.trashed,0)=0 AND coalesce(a.hidden,0)=0
        ${shot ? "AND s.id=?2" : ""} ${meeting ? "AND s.meeting=?3" : ""}
        AND (?4='' OR m.project_id=?4)
        AND (?5 IS NULL OR s.created>=?5) AND (?6 IS NULL OR s.created<?6)
        AND (?7 IS NULL OR elapsed>=?7) AND (?8 IS NULL OR elapsed<?8)
        AND (s.created,s.rowid)<(?10,?11)
      ORDER BY s.created DESC,s.rowid DESC LIMIT ?12 OFFSET ?13`).all(this.workspace,shot,meeting,project,from,until,elapsedFrom,elapsedUntil,
        Number(full), after?.created ?? Number.MAX_SAFE_INTEGER, after?.position ?? Number.MAX_SAFE_INTEGER, limit, offset);
  }

  async searchImages(filter: ImageFilter, query: string | undefined, signal: AbortSignal) {
    signal.throwIfAborted();
    if (!query) return this.images(filter);
    const terms = searchTerms(query);
    const words = await this.index.query(query, "images", signal);
    const page = new RankedPage<string>(filter.offset, filter.limit);
    let after: ImageRow | undefined;
    while (true) {
      signal.throwIfAborted();
      const rows = this.rows({...filter, limit: 32, offset: 0}, true, after);
      for (const row of rows) {
        const match = matchImage({...row, offsetMs: null}, terms, words);
        if (match) page.add({score: match.score, hit: row.id});
      }
      if (rows.length < 32) break;
      after = rows.at(-1);
      await Bun.sleep(0);
    }
    return page.page().items.flatMap(shot => this.rows({...filter, shot, limit: 1, offset: 0}, false).map(row => this.publicImage(row)));
  }

  images(filter: ImageFilter) {
    return this.rows(filter, !!filter.shot).map(row => this.publicImage(row));
  }

  private publicImage(row: ImageRow) {
    const {header} = this.db.query<{header:Uint8Array}, [string]>(`
      SELECT substr(coalesce(e.jpeg,s.jpeg),1,12) header FROM screenshots s
      LEFT JOIN shot_edits e ON e.shot=s.id WHERE s.id=?`).get(row.id)!;
    return {id:row.id,screenshot_id:row.id,meeting_id:row.meeting,meeting_name:row.title,
      created:row.created,captured_at:new Date(row.created).toISOString(),elapsed_seconds:row.elapsed,caption:row.caption,
      detected_text:row.recognized,crop_rect:readCrop(row.crop) ?? undefined,
      mime_type:screenshotFormats[imageFormat(header)].mime};
  }
}
