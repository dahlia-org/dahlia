import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { isMeetingVisible } from "./meeting-selection";

type Session = {id:string;start:number;revision:string|null;last:number|null};
type Entry = {id:string;source:string|null;start:number;end:number|null;text:string};
export type FeedRange = {from:number;to:number|null;order:"time"|"saved"};
export type FeedPosition = {count:number;digest:string};

function timestamp(elapsed:number) {
  const seconds=Math.floor(elapsed);
  return [Math.floor(seconds/3600),Math.floor(seconds/60)%60,seconds%60].map(value=>String(value).padStart(2,"0")).join(":");
}

function offsets(root:string,recording:string):[number,number] {
  const start=(source:string)=>{
    const path=join(root,recording,`${source}.start`);
    return existsSync(path) ? Number(readFileSync(path,"utf8")) : NaN;
  };
  const difference=Math.round((start("mic")-start("system"))*1000);
  return Number.isFinite(difference) ? [Math.max(0,difference),Math.max(0,-difference)] : [0,0];
}

export class TranscriptFeed {
  constructor(private db:Database,private workspace:string,private root:string) {}

  snapshot(meeting:string) {
    if (!isMeetingVisible(this.db,this.workspace,meeting)) return;
    const sessions=this.db.query<Session, [InputId<"meeting">]>(`SELECT r.id,coalesce(r.started,r.created) start,t.current_revision revision,
      (SELECT max(rowid) FROM live_utterances WHERE recording=r.id) AS "last" FROM recordings r
      LEFT JOIN transcripts t ON t.recording=r.id WHERE r.meeting=? ORDER BY r.created,r.rowid`).all(meeting);
    return {workspace:this.workspace,meeting,sessions,version:JSON.stringify(sessions)};
  }

  private *entries(session:Session,order:FeedRange["order"]) {
    const byTime=order==="saved" ? "" : "start,";
    if (session.revision) {
      using statement=this.db.prepare<Entry, [string]>(`SELECT id,source,coalesce(start_ms,0) start,end_ms AS "end",text
        FROM transcript_segments WHERE revision=? ORDER BY ${byTime}ordinal`);
      yield* statement.iterate(session.revision);
    } else {
      using statement=this.db.prepare<Entry, [number,number,InputId<"recording">]>(`SELECT 'live:'||recording||':'||rowid id,
        source,start_ms+shift start,end_ms+shift AS "end",text
        FROM (SELECT rowid,*,CASE WHEN source='mic' THEN ? ELSE ? END shift FROM live_utterances WHERE recording=?)
        ORDER BY ${byTime}rowid`);
      yield* statement.iterate(...offsets(this.root,session.id),session.id);
    }
  }

  page(snapshot:NonNullable<ReturnType<TranscriptFeed["snapshot"]>>,range:FeedRange,limit:number,after?:FeedPosition|string) {
    const {sessions,workspace,meeting}=snapshot;
    const digest=new Bun.CryptoHasher("sha256");
    let count=0, elapsed=0, size=0, more=false;
    let resumed=after===undefined;
    const segments=[];
    const position=()=>({count,digest:digest.copy().digest("hex")});
    const matches=()=>typeof after==="object" && count===after.count && position().digest===after.digest;
    if (matches()) resumed=true;
    session: for (const session of sessions) {
      if (!session.revision && session.last===null) continue;
      let duration=0;
      for (const entry of this.entries(session,range.order)) {
        duration=Math.max(duration,entry.start,entry.end ?? 0);
        const seconds=(elapsed+entry.start)/1000;
        if (seconds<range.from || (range.to!==null && seconds>=range.to)) continue;
        if (resumed && (segments.length===limit || (size && size+entry.text.length>256_000))) { more=true; break session; }
        digest.update(JSON.stringify([entry.id,session.start,elapsed,entry.start,entry.end]));
        count++;
        if (!resumed) {
          resumed=entry.id===after || matches();
          if (typeof after==="object" && count===after.count && !resumed) break session;
          continue;
        }
        if (entry.text.length>1_000_000) throw new Error("Transcript segment too large");
        size+=entry.text.length;
        segments.push({workspace_id:workspace,meeting_id:meeting,segment_id:entry.id,text:entry.text,speaker:entry.source,
          started_at:new Date(session.start+entry.start).toISOString(),elapsed_seconds:seconds,timestamp:timestamp(seconds),
          ended_at:entry.end===null ? null : new Date(session.start+entry.end).toISOString(),
          ended_elapsed_seconds:entry.end===null ? null : (elapsed+entry.end)/1000});
      }
      elapsed+=duration;
    }
    return {segments,more,resumed,position:position()};
  }
}
