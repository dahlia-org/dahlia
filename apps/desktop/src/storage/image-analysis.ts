import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { Crop, ImageProgress, Shot, ShotRevision } from "../contract/media";
import type { ModelChoice } from "../contract/provider";
import type { ImageJob, ImageJobs } from "./image-jobs";

type ImageRow=Pick<Shot,"id"|"created"|"recording"|"offsetMs"|"caption"|"version"> & {
  hidden:number|null;crop:string|null;provider:string|null;model:string|null;generated:number;
  token:string|null;stage:ImageProgress["stage"];status:ImageProgress["status"];attempts:number;automatic:number;
};

export function readCrop(raw: string | null): Crop | null {
  return raw === null ? null : checkedCrop(JSON.parse(raw));
}

export function checkedCrop(value: unknown): Crop {
  if (value && typeof value === "object" && "left" in value && "top" in value && "right" in value && "bottom" in value) {
    const {left,top,right,bottom} = value;
    if (typeof left === "number" && typeof top === "number" && typeof right === "number" && typeof bottom === "number" &&
        0 <= left && left < right && right <= 1 && 0 <= top && top < bottom && bottom <= 1) {
      return {left,top,right,bottom};
    }
  }
  throw new Error("画像の切り抜き範囲を確認してください。");
}

export function meetingShots(db:Database,id:string):Shot[] {
  const rows=db.query<ImageRow, [InputId<"meeting">]>(`SELECT s.id,s.created,s.recording,s.offset_ms AS offsetMs,
    coalesce(a.caption,'') caption,a.hidden,coalesce(e.version,0) version,e.crop,
    j.token,j.stage,j.status,j.attempts,j.destination IS NOT NULL automatic,
    r.provider,r.model,r.generated_caption=a.caption AS "generated"
    FROM screenshots s LEFT JOIN shot_info a ON a.shot=s.id LEFT JOIN shot_edits e ON e.shot=s.id
    LEFT JOIN image_jobs j ON j.shot=s.id LEFT JOIN shot_analysis r ON r.shot=s.id
    WHERE s.meeting=? ORDER BY s.created DESC,s.rowid DESC`).all(id);
  return rows.map(({token,stage,status,attempts,automatic,provider,model,generated,hidden,crop,...shot})=>({
    ...shot,hidden:!!hidden,recognized:shot.version>0,crop:readCrop(crop),
    processing:token ? {token,stage,status,attempts,automatic:!!automatic} : undefined,
    analysis:provider && model ? {provider,model,caption:!!generated} : undefined,
  }));
}

function supplement(local:string,ocr:string) {
  const seen=new Set(local.split(/\r?\n/).map(line=>line.trim()));
  const extra=ocr.split(/\r?\n/).filter(line=>{
    const key=line.trim();
    if (!key || seen.has(key)) return false;
    seen.add(key);
    return true;
  });
  return [local,...extra].filter(Boolean).join("\n");
}

export class ImageAnalysis {
  constructor(private db:Database,private jobs:ImageJobs) {}

  save(job:ImageJob,model:ModelChoice,{caption,ocr}:{caption:string;ocr:string}) {
    this.db.transaction(()=>{
      if (job.stage!=="model" || !this.jobs.current(job)) throw new Error("画像が変更されました。開き直してください。");
      const local=this.db.query<{text:string}, [string]>("SELECT recognized_text text FROM shot_edits WHERE shot=?").get(job.shot)!.text;
      this.db.run<[string,string,string,string,string|null,string]>("INSERT INTO shot_analysis VALUES (?,?,?,?,?,?)",[job.shot,model.provider,model.model,local,caption,ocr]);
      this.db.run<[string,string]>("INSERT INTO shot_info VALUES (?,?,0)",[job.shot,caption]);
      this.db.run<[string,string]>("UPDATE shot_edits SET recognized_text=? WHERE shot=?",[supplement(local,ocr),job.shot]);
      this.jobs.discard(job);
    })();
  }

  remove({id,shot,version}:ShotRevision) {
    this.db.transaction(()=>{
      const result=this.db.query<{text:string}, [InputId<"meeting">,string,number]>(`SELECT r.local_text text FROM shot_analysis r
        JOIN screenshots s ON s.id=r.shot JOIN shot_edits e ON e.shot=s.id WHERE s.meeting=? AND s.id=? AND e.version=?`)
        .get(id,shot,version);
      if (!result) throw new Error("画像が変更されました。開き直してください。");
      this.clearCaption(shot);
      this.db.run<[string,string]>("UPDATE shot_edits SET recognized_text=? WHERE shot=?",[result.text,shot]);
      this.db.run<[string]>("DELETE FROM shot_analysis WHERE shot=?",[shot]);
    })();
  }

  edited(shot:string,crop:Crop|null,text:string) {
    this.jobs.stopForEdit(shot);
    const current=this.db.query<{crop:string|null; ocr:string}, [string]>(`SELECT e.crop,r.model_text ocr
      FROM shot_analysis r JOIN shot_edits e ON e.shot=r.shot WHERE r.shot=?`).get(shot);
    if (!current) return text;
    const before=readCrop(current.crop);
    if (before?.left!==crop?.left || before?.top!==crop?.top || before?.right!==crop?.right || before?.bottom!==crop?.bottom) {
      this.clearCaption(shot);
      this.db.run<[string]>("DELETE FROM shot_analysis WHERE shot=?",[shot]);
      return text;
    }
    this.db.run<[string,string]>("UPDATE shot_analysis SET local_text=? WHERE shot=?",[text,shot]);
    return supplement(text,current.ocr);
  }

  private clearCaption(shot:string) {
    this.db.run<[string,string]>(`UPDATE shot_info SET caption='' WHERE shot=? AND caption=(
      SELECT generated_caption FROM shot_analysis WHERE shot=?)`,[shot,shot]);
  }
}
