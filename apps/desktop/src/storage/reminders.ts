import type { Database } from "bun:sqlite";
import type { Reminder, ReminderDraft, TaskRequests } from "../contract/tasks";

export function validateReminder({at,note}:ReminderDraft, now:number) {
  if (!Number.isSafeInteger(at) || at<=now || !Number.isFinite(new Date(at).getTime())) throw new Error("これからの日時を指定してください。");
  if (typeof note!=="string" || !note.trim() || Array.from(note.trim()).length>500 || note.includes("\0")) {
    throw new Error("依頼内容を500文字以内で入力してください。");
  }
  return {at,note:note.trim()};
}

const scoped = `FROM agent_reminders r JOIN agents a ON a.id=r.agent WHERE a.workspace=?1 AND r.agent=?2`;

export class Reminders {
  constructor(private db:Database, private workspace:string) {}

  list(agent:string, offset=0, limit=-1) {
    return this.db.query<Reminder, [string,string,number,number]>(`SELECT r.id,r.due AS at,r.note,r.homeContext ${scoped}
      ORDER BY r.due,r.id LIMIT ?3 OFFSET ?4`).all(this.workspace,agent,limit,offset);
  }

  get(agent:string,id:string) {
    const item = this.db.query<Reminder, [string,string,string]>(`SELECT r.id,r.due AS at,r.note,r.homeContext ${scoped} AND r.id=?3`)
      .get(this.workspace,agent,id);
    if (!item) throw new Error("リマインダーはすでに実行または変更されました。");
    return item;
  }

  save(input:TaskRequests["saveReminder"]["params"], now=Date.now()) {
    const {agent,replace} = input;
    const {at,note} = validateReminder(input,now);
    return this.db.transaction(()=>{
      const homeContext=replace===undefined ? 1 : this.get(agent,replace).homeContext ?? 0;
      if (replace !== undefined) this.cancel(agent,[replace]);
      const prior = this.db.query<{id:string}, [string,string,number,string]>(`SELECT r.id ${scoped} AND r.due=?3 AND r.note=?4`)
        .get(this.workspace,agent,at,note);
      if (prior) return prior.id;
      const id = crypto.randomUUID();
      if (!this.db.run<[string,number,string,number,string,string]>(`INSERT INTO agent_reminders(id,agent,due,note,homeContext)
        SELECT ?,id,?,?,? FROM agents WHERE id=? AND workspace=?`,[id,at,note,homeContext,agent,this.workspace]).changes) throw new Error("Bot が見つかりません。");
      return id;
    })();
  }

  cancel(agent:string, ids:string[]) {
    this.db.transaction(()=>{
      for (const id of ids) {
        this.get(agent,id);
        this.db.run<[string,string]>("DELETE FROM agent_reminders WHERE agent=? AND id=?",[agent,id]);
      }
    })();
  }

  dispatch(now:number, enqueue:(agent:string,prompt:string,homeContext:boolean)=>void) {
    return this.db.transaction(()=>{
      const ready = this.db.query<{id:string; agent:string; note:string; homeContext:number}, [string,number]>(`SELECT r.id,r.agent,r.note,r.homeContext
        FROM agent_reminders r JOIN agents a ON a.id=r.agent WHERE a.workspace=? AND a.paused=0 AND r.due<=?
        ORDER BY r.due,r.id LIMIT 50`).all(this.workspace,now);
      for (const item of ready) {
        enqueue(item.agent,item.note,item.homeContext===1);
        this.db.run<[string]>("DELETE FROM agent_reminders WHERE id=?",[item.id]);
      }
      return ready.length;
    })();
  }
}
