import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { DisplayLanguage } from "../contract/appearance";
import { intakeKind } from "../contract/gateway";
import type { IntakeSource } from "../contract/intake";
import type { ModelChoice } from "../contract/provider";
import { recordAgentEvent } from "./agent-events";
import type { AssistantStore } from "./assistant";
import type { TaskModels } from "./task-models";

export type RunningSource=IntakeSource & {destination:ModelChoice};
export type IntakeItem={key:string; note:string; occurred:number; topic?:string; reference?:string; url?:string};

export class IntakeItems {
  constructor(private db:Database,private workspace:string,private assistant:AssistantStore,private models:TaskModels) {}

  recorded(source:string,key:string) {
    return !!this.db.query<{"1":number}, [string,string]>(`SELECT 1 FROM intake_sources selected
      JOIN intake_sources peer ON peer.agent=selected.agent AND
        json_extract(peer.connection,'$.host','$.service','$.registration') =
        json_extract(selected.connection,'$.host','$.service','$.registration')
      JOIN intake_items item ON item.source=peer.id WHERE selected.id=? AND item.itemKey=? LIMIT 1`).get(source,key);
  }

  deliver(source:RunningSource,item:IntakeItem,now:number,display:DisplayLanguage) {
    if (this.recorded(source.id,item.key)) return false;
    const {agent,rule,connection,destination}=source;
    const id=crypto.randomUUID();
    const prompt=display==="ja" ? `取り込み: ${rule.name}` : `Intake: ${rule.name}`;
    this.db.run<[string,string,string,number]>(`INSERT INTO tasks(id,agent,prompt,created,status,notice,origin,runMode)
      VALUES (?,?,?,?,'completed','suggestion','automatic','automatic')`,[id,agent,prompt,now]);
    const owner={id:agent,scope:"agent" as const};
    const thread=this.assistant.append(owner,undefined,"user",prompt,{task:id});
    this.assistant.append(owner,thread,"assistant",item.note,{task:id});
    this.db.run<[InputId<"thread">|null,string]>("UPDATE tasks SET thread=? WHERE id=?",[thread,id]);
    this.models.pin(id,agent,destination);
    this.db.run<[string,string,string,string|null,string|null,number,string|null]>(`INSERT INTO intake_items(source,itemKey,task,topic,reference,occurred,url) VALUES(?,?,?,?,?,?,?)`,
      [source.id,item.key,id,item.topic ?? null,item.reference ?? null,Math.min(now,item.occurred),item.url ?? null]);
    const kind=intakeKind(connection.service);
    recordAgentEvent(this.db,id,agent,kind==="mail" || kind==="slack" ? kind : "external",now);
    return true;
  }

  link(agent:string,task:string) {
    return this.db.query<{url:string|null}, [string,string,string]>(`SELECT item.url FROM intake_items item
      JOIN tasks t ON t.id=item.task JOIN intake_sources s ON s.id=item.source AND s.agent=t.agent
      JOIN agents a ON a.id=t.agent WHERE a.workspace=? AND t.agent=? AND t.id=?`).get(this.workspace,agent,task)?.url;
  }
}
