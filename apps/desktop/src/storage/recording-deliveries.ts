import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { Thinking } from "../contract/provider";
import type { Schedule } from "../contract/tasks";
import { captureSignals } from "./recording-signals";
import { enqueueScheduledTask } from "./schedules";
import type { TaskModels } from "./task-models";

type RecordingTrigger="started"|"finished";
type Delivery=Schedule & {
  position:number; recording:string; meeting:string; received:number; trigger:RecordingTrigger;
  provider:string; model:string; thinking:Thinking|null;
};

export class RecordingDeliveries {
  private cursor=0;

  constructor(private db:Database,private workspace:string,private models:TaskModels) {}

  capture(recording:string,trigger:RecordingTrigger,received:number,autoTranscribe=false) {
    let signalsSaved=true;
    try { this.db.transaction(()=>captureSignals(this.db,this.workspace,recording,trigger,received,autoTranscribe))(); }
    catch { signalsSaved=false; }
    try {
      this.db.transaction(()=>this.db.run<[string,number,string,string]>(`INSERT INTO recording_deliveries(schedule,recording,trigger,received,provider,model,thinking)
        SELECT s.id,?,s.trigger,?,coalesce(m.provider,''),coalesce(m.model,''),m.thinking
        FROM schedules s JOIN agents a ON a.id=s.agent LEFT JOIN agent_models m ON m.agent=a.id AND m.kind='unattended'
        WHERE a.workspace=? AND a.paused=0 AND s.enabled=1 AND s.trigger=?`,
        [recording,received,this.workspace,trigger]))();
      return signalsSaved;
    } catch { return false; }
  }

  pending(agent?:string) {
    return this.db.query<{total:number}, [string,string|null]>(`SELECT count(*) AS total FROM recording_deliveries d
      JOIN schedules s ON s.id=d.schedule JOIN agents a ON a.id=s.agent
      WHERE a.workspace=?1 AND (?2 IS NULL OR s.agent=?2)`).get(this.workspace,agent ?? null)!.total;
  }

  drain() {
    const batch=this.db.query<Delivery, [string,number]>(`SELECT s.*,d.rowid AS position,d.recording,d.received,d.provider,d.model,d.thinking,r.meeting
      FROM recording_deliveries d JOIN schedules s ON s.id=d.schedule AND s.trigger=d.trigger JOIN agents a ON a.id=s.agent
      JOIN recordings r ON r.id=d.recording JOIN meetings m ON m.id=r.meeting AND m.workspace=a.workspace
      WHERE a.workspace=? ORDER BY d.rowid<=?2,d.rowid LIMIT 50`).all(this.workspace,this.cursor);
    let delivered=0;
    for (const item of batch) {
      try { this.db.transaction(()=>this.deliver(item))(); delivered++; }
      catch { continue; }
    }
    if (delivered<batch.length) console.warn("Recording task delivery deferred");
    this.cursor=batch.length===50 ? batch.at(-1)!.position : 0;
    return delivered;
  }

  private deliver(item:Delivery) {
    const {id,recording,trigger,received,meeting,provider,model,thinking}=item;
    if (!this.db.run<[string,InputId<"recording">,string]>("DELETE FROM recording_deliveries WHERE schedule=? AND recording=? AND trigger=?",[id,recording,trigger]).changes) return;
    if (this.db.query<{"1":number}, [string,InputId<"recording">,string]>("SELECT 1 FROM task_recordings WHERE schedule=? AND recording=? AND trigger=?").get(id,recording,trigger)) return;
    const destination={provider,model,thinking:thinking ?? undefined};
    const task=enqueueScheduledTask(this.db,this.models,item,received,{meeting,destination});
    this.db.run<[string,string,string,string]>("INSERT INTO task_recordings(task,schedule,recording,trigger) VALUES (?,?,?,?)",[task,id,recording,trigger]);
  }
}
