import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { readThread } from "./worker-threads";
import type { AutomationRoute } from "../contract/automation";
import type { AgentTurn } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import { endNotice, finishWork, startWork } from "./chat-work";

type CurrentThread={thread:string;last:number|null;blocked:number};
type Destination={agent:string;thread:string;last:number|null};
export type GreetingDestination=Pick<ModelChoice,"provider"|"model"> & {connection:string};
export type PendingGreeting=GreetingDestination & {agent:string;thread:string;revision:number};
const currentDialogue=`SELECT chat.id thread FROM threads chat
  WHERE chat.workspace=? AND chat.agent=? AND chat.meeting IS NULL AND chat.archived=0 AND chat.settled=0
    AND NOT EXISTS(SELECT 1 FROM tasks WHERE thread=chat.id)
  ORDER BY max(chat.updated,chat.restored) DESC,chat.restored DESC,chat.rowid DESC LIMIT 1`;

export class AgentTurnStore {
  constructor(private db:Database,private workspace:string) {}

  currentThread(agent:string) {
    return this.db.query<{thread:InputId<"thread">}, [string,string]>(currentDialogue).get(this.workspace,agent)?.thread ?? "";
  }

  renameCurrent(agent:string,name:string) {
    this.db.run<[string,string,string]>(`UPDATE threads SET title=? WHERE agent_title=1 AND id=(${currentDialogue})`,[name,this.workspace,agent]);
  }

  reserveGreeting(agent:string,{provider,model,connection}:GreetingDestination) {
    const {thread}=this.open(agent);
    this.db.run<[string,string,string,string,string,string]>(`INSERT INTO agent_greetings(agent,thread,revision,provider,model,connection)
      SELECT id,?,revision,?,?,? FROM agents WHERE workspace=? AND id=?`,[thread,provider,model,connection,this.workspace,agent]);
  }

  greeting(agent?:string) {
    return this.db.query<PendingGreeting, [string,string|null]>(`SELECT request.* FROM agent_greetings request
      JOIN agents owner ON request.agent=owner.id WHERE owner.workspace=?1 AND (?2 IS NULL OR request.agent=?2)
      ORDER BY request.rowid LIMIT 1`).get(this.workspace,agent ?? null);
  }

  takeGreeting(agent:string,thread:string) {
    return this.db.run<[string,InputId<"thread">,string]>(`DELETE FROM agent_greetings WHERE agent=? AND thread=?
      AND agent IN (SELECT id FROM agents WHERE workspace=?)`,[agent,thread,this.workspace]).changes>0;
  }

  current(agent:string) {
    return this.db.query<CurrentThread, [string,string]>(`SELECT dialogue.thread,
      (SELECT max(rowid) FROM messages WHERE thread=dialogue.thread) AS "last",
      EXISTS(SELECT 1 FROM chat_attempts WHERE thread=dialogue.thread) blocked
      FROM (${currentDialogue}) dialogue`).get(this.workspace,agent);
  }

  open(agent:string):Destination {
    const current=this.current(agent);
    if (current?.blocked) throw new Error("会話の送信状況を確認してください。");
    if (current) return {agent,thread:current.thread,last:current.last};
    const thread=crypto.randomUUID();
    const inserted=this.db.run<[string,number,string,string]>(`INSERT INTO threads(id,workspace,agent,title,updated,private_dialogue,agent_title)
      SELECT ?,workspace,id,name,?,1,1 FROM agents WHERE workspace=? AND id=?`,[thread,Date.now(),this.workspace,agent]);
    if (!inserted.changes) throw new Error("Bot が見つかりません。");
    return {agent,thread,last:null};
  }

  matches({agent,thread,last}:Destination,revision?:number) {
    if (revision!==undefined && !this.db.query<{"1":number}, [string,string,number]>("SELECT 1 FROM agents WHERE workspace=? AND id=? AND revision=?").get(this.workspace,agent,revision)) return false;
    const current=this.current(agent);
    return current?.thread===thread && current.last===last && !current.blocked;
  }

  automationThread(agent:string,target:AutomationRoute["runsIn"]|AutomationRoute["resultsTo"]) {
    const thread=target==="home" ? this.currentThread(agent) : typeof target==="object" ? target.thread : undefined;
    if (!thread) return;
    const ready=this.db.query<{last:number|null}, [string,string,string]>(`SELECT (SELECT max(rowid) FROM messages WHERE thread=c.id) AS "last"
      FROM threads c WHERE c.workspace=? AND c.agent=? AND c.id=? AND c.meeting IS NULL AND c.archived=0 AND c.settled=0
        AND NOT EXISTS(SELECT 1 FROM tasks WHERE thread=c.id)
        AND NOT EXISTS(SELECT 1 FROM chat_attempts WHERE thread=c.id)
        AND NOT EXISTS(SELECT 1 FROM chat_work WHERE thread=c.id AND status='running')`).get(this.workspace,agent,thread);
    if (!ready) throw new Error("会話を確認してください。");
    return {thread,last:ready.last};
  }

  validateRoute(agent:string,route?:AutomationRoute) {
    if (!route) return;
    for (const target of [route.runsIn,route.resultsTo]) {
      if (typeof target!=="object" || !target) continue;
      const chat=readThread(this.db,[this.workspace,null,agent],target.thread);
      if (!chat || chat.archived || chat.settled || chat.worker) throw new Error("会話を確認してください。");
    }
  }

  deliver(agent:string,target:AutomationRoute["resultsTo"],body:string) {
    if (target!=="home" && typeof target!=="object") return;
    const {thread}=this.automationThread(agent,target) ?? this.open(agent);
    this.message(thread,"notice",crypto.randomUUID(),body,target==="home");
  }

  beginWork({thread}:Destination,attempt:string,started:number) {
    startWork(this.db,{thread,attempt},null,started);
  }

  endWork({thread}:Destination,attempt:string,status:"failed"|"cancelled") {
    endNotice(this.db,{thread,attempt},status);
  }

  finish(destination:Destination,kind:AgentTurn,attempt:string,body:string) {
    this.db.transaction(()=>{
      if (!this.matches(destination) || !body.trim() || !this.db.query<{"1":number}, [InputId<"thread">,string]>("SELECT 1 FROM chat_work WHERE thread=? AND attempt=? AND status='running'")
        .get(destination.thread,attempt)) throw new Error("会話を確認してください。");
      this.message(destination.thread,kind,attempt,body,true);
      finishWork(this.db,{thread:destination.thread,attempt},"answered");
    })();
  }

  private message(thread:string,kind:AgentTurn,attempt:string,body:string,promote:boolean) {
    const now=Date.now();
    // Delivering to a named chat must not make it the next Home.
    if (promote) this.db.run<[number,string]>("UPDATE threads SET updated=?,restored=0 WHERE id=?",[now,thread]);
    this.db.run<[InputId<"thread">]>("UPDATE messages SET unread_reply=NULL WHERE thread=? AND unread_reply IS NOT NULL",[thread]);
    this.db.run<[string,string,number,string|null,string|null]>(`INSERT INTO messages(thread,role,body,created,unread_reply,agent_turn)
      VALUES (?,'assistant',?,?,?,?)`,[thread,body,now,attempt,kind]);
  }
}
