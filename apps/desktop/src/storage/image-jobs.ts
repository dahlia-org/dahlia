import type { Database } from "bun:sqlite";
import type { AIPreferences } from "../contract/ai-preferences";
import { imagePlan, samePlan } from "../contract/generation-models";
import type { ImageJobAction, ImageProgress, ShotRevision } from "../contract/media";

export function migrateImageJobs(db:Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS image_consent(workspace TEXT PRIMARY KEY REFERENCES workspaces(id),since INTEGER NOT NULL,connection TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS image_jobs(
      shot TEXT PRIMARY KEY REFERENCES screenshots(id) ON DELETE CASCADE, token TEXT NOT NULL UNIQUE,
      stage TEXT NOT NULL CHECK(stage IN ('device','model')), status TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0,
      due INTEGER NOT NULL DEFAULT 0, destination TEXT, CHECK(stage='device' OR destination IS NOT NULL)
    );
    CREATE INDEX IF NOT EXISTS image_ready ON image_jobs(stage,status,due);
    CREATE TABLE IF NOT EXISTS shot_analysis(
      shot TEXT PRIMARY KEY REFERENCES shot_edits(shot) ON DELETE CASCADE, provider TEXT NOT NULL, model TEXT NOT NULL,
      local_text TEXT NOT NULL, generated_caption TEXT, model_text TEXT NOT NULL
    );
    PRAGMA user_version=79;
  `))();
}

export function updateImageConsent(db:Database,workspace:string,previous:AIPreferences,next:AIPreferences,connection?:string) {
  const sameModels=samePlan(imagePlan(previous),imagePlan(next));
  if (previous.analyzeCaptures===next.analyzeCaptures && (!next.analyzeCaptures || previous.language===next.language && sameModels)) return;
  if (!next.analyzeCaptures) db.run("DELETE FROM image_consent WHERE workspace=?",[workspace]);
  else if (previous.analyzeCaptures && sameModels) db.run("UPDATE image_consent SET since=? WHERE workspace=?",[Date.now(),workspace]);
  else {
    if (!connection) throw new Error("設定で画像認識モデルの接続を確認してください。");
    db.run("INSERT OR REPLACE INTO image_consent VALUES (?,?,?)",[workspace,Date.now(),connection]);
  }
  revokeImageJobs(db,workspace,null);
}

function revokeImageJobs(db:Database,workspace:string,keep:string|null) {
  const filter=`destination IS NOT NULL AND destination IS NOT ? AND shot IN (
    SELECT s.id FROM screenshots s JOIN meetings m ON s.meeting=m.id WHERE m.workspace=?)`;
  db.run(`DELETE FROM image_jobs WHERE stage='model' AND ${filter}`,[keep,workspace]);
  db.run(`UPDATE image_jobs SET destination=NULL WHERE stage='device' AND ${filter}`,[keep,workspace]);
}

export function imageDestination(settings:AIPreferences,connection?:string) {
  return settings.analyzeCaptures && connection && settings.imageModel ?
    JSON.stringify([connection,imagePlan(settings),settings.language]) : null;
}

type Stage=ImageProgress["stage"];
export type ImageJob=ShotRevision & {token:string;stage:Stage;attempts:number;destination:string|null};
const outdated=()=>new Error("画像が変更されました。開き直してください。");

export class ImageJobs {
  constructor(private db:Database,private workspace:string) {}

  enqueue(shot:string,settings:AIPreferences,connection?:string) {
    this.db.run(`INSERT INTO image_jobs(shot,token,stage,status,destination)
      SELECT s.id,?,'device','queued',CASE WHEN s.created>=c.since AND c.connection=? THEN ? END FROM screenshots s
      JOIN meetings m ON m.id=s.meeting LEFT JOIN meeting_info i ON i.meeting=m.id
      LEFT JOIN image_consent c ON c.workspace=m.workspace
      WHERE s.id=? AND m.workspace=? AND coalesce(i.trashed,0)=0`,
      [crypto.randomUUID(),connection ?? null,imageDestination(settings,connection),shot,this.workspace]);
  }

  recover() {
    this.db.run(`UPDATE image_jobs SET status=CASE WHEN stage='device' THEN 'queued' ELSE 'interrupted' END
      WHERE status='running'`);
  }

  reconcile(destination:string|null) {
    this.db.transaction(()=>revokeImageJobs(this.db,this.workspace,destination))();
  }

  nextDue(stage:Stage) {
    return this.db.query<{due:number|null},[Stage,string]>(`SELECT min(j.due) due FROM image_jobs j
      JOIN screenshots s ON s.id=j.shot JOIN meetings m ON m.id=s.meeting
      WHERE j.stage=? AND j.status='queued' AND m.workspace=?`).get(stage,this.workspace)?.due;
  }

  claim(stage:Stage) {
    return this.db.transaction(()=>{
      const job=this.db.query<ImageJob,[Stage,number,string]>(`SELECT s.meeting id,j.shot,j.stage,j.token,j.attempts,j.destination,
        coalesce(e.version,0) version FROM image_jobs j JOIN screenshots s ON s.id=j.shot JOIN meetings m ON m.id=s.meeting
        LEFT JOIN shot_edits e ON e.shot=j.shot WHERE j.stage=? AND j.status='queued' AND j.due<=? AND m.workspace=?
        ORDER BY j.due,j.rowid LIMIT 1`).get(stage,Date.now(),this.workspace);
      if (job) this.db.run("UPDATE image_jobs SET status='running' WHERE token=?",[job.token]);
      return job;
    })();
  }

  current(job:ImageJob) {
    return !!this.db.query(`SELECT 1 FROM image_jobs j JOIN screenshots s ON s.id=j.shot
      LEFT JOIN meeting_info i ON i.meeting=s.meeting LEFT JOIN shot_edits e ON e.shot=j.shot
      LEFT JOIN shot_info a ON a.shot=j.shot WHERE j.token=? AND j.stage=? AND j.status='running' AND s.meeting=?
      AND j.shot=? AND coalesce(i.trashed,0)=0 AND coalesce(e.version,0)=?
      AND (j.stage='device' OR (a.shot IS NULL AND j.destination=?))`)
      .get(job.token,job.stage,job.id,job.shot,job.version,job.destination);
  }

  recognized(job:ImageJob,text:string) {
    this.db.transaction(()=>{
      if (job.stage!=="device" || !this.current(job)) throw outdated();
      this.db.run(`INSERT INTO shot_edits(shot,version,recognized_text) VALUES (?,1,?)
        ON CONFLICT(shot) DO UPDATE SET version=version+1,recognized_text=excluded.recognized_text`,[job.shot,text]);
      if (!this.db.run(`UPDATE image_jobs SET stage='model',status='queued',attempts=0,due=0
        WHERE token=? AND destination IS NOT NULL`,[job.token]).changes) this.discard(job);
    })();
  }

  discard(job:ImageJob) {
    this.db.run("DELETE FROM image_jobs WHERE token=? AND stage=?",[job.token,job.stage]);
  }

  stopForEdit(shot:string) {
    return this.db.run("DELETE FROM image_jobs WHERE shot=?",[shot]).changes>0;
  }

  defer(job:ImageJob,reason:"error"|"waiting"|"interrupted") {
    const attempts=job.attempts+Number(reason==="error");
    const status=reason==="error" ? attempts>=5 ? "failed" : "queued" : reason;
    const due=Date.now()+Math.min(300_000,5_000*4**(attempts-1));
    this.db.run(`UPDATE image_jobs SET attempts=?,status=?,due=? WHERE token=? AND stage=? AND status='running'`,
      [attempts,status,due,job.token,job.stage]);
  }

  control({id,shot,token,action}:ImageJobAction) {
    const filter="token=? AND shot=? AND shot IN (SELECT id FROM screenshots WHERE meeting=?)";
    const result=action==="stop" ? this.db.run(`DELETE FROM image_jobs WHERE ${filter}`,[token,shot,id]) :
      action==="retry" && this.db.run(`UPDATE image_jobs SET token=?,status='queued',due=0,attempts=0
        WHERE ${filter} AND status IN ('interrupted','waiting','failed')`,[crypto.randomUUID(),token,shot,id]);
    if (!result || !result.changes) throw outdated();
  }
}
