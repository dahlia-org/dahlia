import type { Database } from "bun:sqlite";
import { validateScheduleName, weekdays, type PersonalDraft, type PersonalSchedule, type TaskRequests } from "../contract/tasks";
import { validatePrompt } from "./task-replies";
import { advanceClock, nextRun } from "./schedule-clock";

type Row=Pick<PersonalSchedule,"id"|"revision"|"due"|"status"|"thread"> & {draft:string;enabled:number;anchor:number;lastDay:number|null};
const zone=()=>Intl.DateTimeFormat().resolvedOptions().timeZone;
function verify(changes:number) {
  if (!changes) throw new Error("オートメーションが変更されました。開き直してください。");
}
function dueFor(draft:PersonalDraft,now:number) {
  if (draft.at===undefined) return nextRun(draft,now);
  if (!Number.isSafeInteger(draft.at) || draft.at<=now || draft.at>8640000000000000) throw new Error("これからの日時を指定してください。");
  return draft.at;
}

export class PersonalSchedules {
  constructor(private db:Database,private workspace:string) {
    db.run<[string]>("UPDATE personal_schedules SET status='failed' WHERE workspace=? AND status='running'",[workspace]);
  }

  list():PersonalSchedule[] {
    return this.db.query<Row,[string]>("SELECT * FROM personal_schedules WHERE workspace=? ORDER BY rowid DESC").all(this.workspace)
      .map(({draft,id,revision,due,status,thread,enabled})=>({...JSON.parse(draft),id,revision,due,status,thread,enabled:!!enabled}));
  }

  private current(id:string,revision:number) {
    const row=this.db.query<Row,[string,string,number]>("SELECT * FROM personal_schedules WHERE workspace=? AND id=? AND revision=?").get(this.workspace,id,revision);
    if (!row) throw new Error("オートメーションが変更されました。開き直してください。");
    return row;
  }

  save({name,trigger,minutes,prompt,cron,at,previous}:TaskRequests["savePersonalSchedule"]["params"],now=Date.now()) {
    validateScheduleName(name);
    validatePrompt(prompt);
    if (![...weekdays,"daily","weekday","cron"].includes(trigger)) throw new Error("オートメーションの設定を確認してください。");
    const draft:PersonalDraft=at===undefined ? {name,trigger,minutes,prompt,cron} : {name,trigger:"daily",minutes:0,prompt,at};
    if (previous) {
      const saved:PersonalDraft=JSON.parse(this.current(previous.id,previous.revision).draft);
      if (saved.trigger===draft.trigger && saved.minutes===draft.minutes && saved.cron===draft.cron && saved.at===draft.at) {
        verify(this.db.run<[string,string,string,number]>(`UPDATE personal_schedules SET draft=?,revision=revision+1
          WHERE workspace=? AND id=? AND revision=? AND status<>'running'`,
          [JSON.stringify(draft),this.workspace,previous.id,previous.revision]).changes);
        return;
      }
    }
    const due=dueFor(draft,now);
    if (!previous) {
      this.db.run<[string,string,string,number|null,string,number]>(`INSERT INTO personal_schedules(id,workspace,draft,due,zone,anchor)
        VALUES(?,?,?,?,?,?)`,[crypto.randomUUID(),this.workspace,JSON.stringify(draft),due,zone(),now]);
    } else {
      verify(this.db.run<[string,number|null,string,number,string,string,number]>(`UPDATE personal_schedules SET draft=?,due=?,zone=?,anchor=?,lastDay=NULL,
        revision=revision+1,status='ready' WHERE workspace=? AND id=? AND revision=? AND status<>'running'`,
        [JSON.stringify(draft),due,zone(),now,this.workspace,previous.id,previous.revision]).changes);
    }
  }

  change({id,revision,action}:TaskRequests["changePersonalSchedule"]["params"],now=Date.now()) {
    if (action==="delete") {
      verify(this.db.run<[string,string,number]>("DELETE FROM personal_schedules WHERE workspace=? AND id=? AND revision=?",[this.workspace,id,revision]).changes);
      return;
    }
    const row=this.current(id,revision);
    if (action!=="pause" && action!=="resume") throw new Error("オートメーションの設定を確認してください。");
    const due=action==="resume" ? dueFor(JSON.parse(row.draft),now) : row.due;
    this.db.run<[number,number|null,string,number,string]>(`UPDATE personal_schedules SET enabled=?,due=?,zone=?,anchor=?,lastDay=NULL,
      revision=revision+1 WHERE id=?`,[Number(action==="resume"),due,zone(),now,id]);
  }

  claim(now:number,retimed?:()=>void) {
    const current=zone();
    let changed=false;
    const job=this.db.transaction(()=>{
      const rows=this.db.query<Row,[string,number,string]>(`SELECT * FROM personal_schedules WHERE workspace=? AND enabled=1 AND status<>'running'
        AND due IS NOT NULL AND (due<=? OR zone<>?) ORDER BY due,rowid`).all(this.workspace,now,current);
      for (const row of rows) {
        const draft:PersonalDraft=JSON.parse(row.draft);
        const {fire,due,clock}=draft.at===undefined ? advanceClock({...draft,anchor:row.anchor,lastDay:row.lastDay},now)
          : {fire:draft.at<=now,due:draft.at<=now ? null : draft.at,clock:row};
        this.db.run<[number|null,string,number,number|null,string,number,string]>(`UPDATE personal_schedules SET due=?,zone=?,anchor=?,lastDay=?,
          status=?,revision=revision+? WHERE id=?`,[due,current,clock?.anchor ?? now,clock?.lastDay ?? null,fire ? "running" : row.status,Number(fire),row.id]);
        if (fire) return {id:row.id,prompt:draft.prompt};
        changed=true;
      }
    })();
    if (!job && changed) retimed?.();
    return job;
  }

  finish(id:string,thread?:string) {
    this.db.run<[string,string|null,string]>("UPDATE personal_schedules SET status=?,thread=? WHERE id=? AND status='running'",[thread ? "done" : "failed",thread ?? null,id]);
  }
}
