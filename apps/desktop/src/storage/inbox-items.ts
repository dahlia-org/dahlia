import type { Database } from "bun:sqlite";
import { itemLimits, type InboxItem, type ItemDecision, type ItemDraft, type ItemQuery, type PendingItem } from "../contract/inbox-items";
import { recordAgentEvent } from "./agent-events";

const pageSize=30;
const dismissalWindow=30*86400000;
const changed="この項目はすでに更新されました。受信箱を開き直してください。";
const fields="item.id,item.agent,item.created,item.kind,item.title,item.task,chat.id AS thread";
const scope=`FROM agent_items item JOIN agents owner ON owner.id=item.agent
  LEFT JOIN tasks related ON related.id=item.task AND related.agent=item.agent
  LEFT JOIN threads chat ON chat.id=related.thread AND chat.agent=item.agent AND chat.workspace=owner.workspace AND chat.archived=0
  WHERE owner.workspace=?1`;
type Row=Omit<InboxItem,"options"> & {options:string};

export function storedOptions(raw:string):string[] {
  const options:unknown=JSON.parse(raw);
  if (!Array.isArray(options) || options.length>itemLimits.options || !options.every(option=>typeof option==="string" && option.trim() && !option.includes("\0") && Array.from(option).length<=itemLimits.option)) throw new Error("Invalid inbox options");
  return options;
}

function answerFor(kind:InboxItem["kind"],input:ItemDecision) {
  if (input.action==="acknowledge" && kind==="report" || input.action==="dismiss" && kind!=="report") return null;
  if (input.action==="accept" && kind==="suggestion") return "accepted";
  if (input.action==="answer" && kind==="question" && typeof input.answer==="string") {
    const answer=input.answer.trim();
    if (answer && !answer.includes("\0") && Array.from(answer).length<=itemLimits.body) return answer;
  }
  throw new Error("回答の内容を確認してください。");
}

export class InboxItems {
  constructor(private db:Database,private workspace:string) {}

  list({agent,before,resolved}:ItemQuery) {
    if (typeof resolved!=="boolean") throw new Error("Invalid inbox filter");
    const rows=this.db.query<Row, [string,string|null,string|null]>(`SELECT ${fields},item.body,item.options,item.recommended,
      item.status,item.revision,item.answer ${scope} AND (?2 IS NULL OR item.agent=?2)
      AND item.status ${resolved ? "<>" : "="} 'open'
      AND (?3 IS NULL OR (item.created,item.id)<(SELECT prev.created,prev.id FROM agent_items prev JOIN agents agent ON agent.id=prev.agent
        WHERE prev.id=?3 AND agent.workspace=?1 AND (?2 IS NULL OR prev.agent=?2)))
      ORDER BY item.created DESC,item.id DESC LIMIT ${pageSize+1}`).all(this.workspace,agent ?? null,before ?? null);
    const items:InboxItem[]=rows.slice(0,pageSize).map(row=>{
      try { return {...row,options:storedOptions(row.options)}; }
      catch { return {...row,options:[],recommended:null}; }
    });
    return {items,next:rows.length>pageSize ? items.at(-1)!.id : undefined};
  }

  pending(agent:string,offset:number,limit:number) {
    return this.db.query<PendingItem, [string,string,number,number]>(`SELECT item.id,item.created,item.kind,item.title,item.task,chat.id AS thread
      ${scope} AND item.agent=?2 AND item.status='open' ORDER BY item.created DESC,item.id DESC LIMIT ?3 OFFSET ?4`)
      .all(this.workspace,agent,limit,offset);
  }

  create(agent:string,attempt:string,draft:ItemDraft,task:string|null,now=Date.now()) {
    const {title,kind,body,options,recommended}=draft;
    const signature=Bun.SHA256.hash(JSON.stringify([kind,title,body,options,recommended,task]),"hex");
    return this.db.transaction(()=>{
      const previous=this.db.query<{id:string}, [string,string,string,string]>(`SELECT item.id ${scope} AND item.agent=?2 AND item.attempt=?3 AND item.signature=?4`)
        .get(this.workspace,agent,attempt,signature);
      if (previous) return {item_id:previous.id,duplicate:true};
      if (kind==="suggestion" && this.db.query<{"1":number}, [string,string,string,number]>(`SELECT 1 ${scope} AND item.agent=?2 AND item.kind='suggestion'
        AND item.title=?3 AND item.status='dismissed' AND item.updated>=?4`).get(this.workspace,agent,title,now-dismissalWindow)) {
        throw new Error("Recently dismissed. Do not suggest this again.");
      }
      const id=crypto.randomUUID();
      const result=this.db.run<[string,string,string,number,number,string,string,string,string,number|null,string|null,string,string,string|null,string|null]>(`INSERT INTO agent_items(id,agent,attempt,signature,created,updated,kind,title,body,options,recommended,task)
        SELECT ?,id,?,?,?,?,?,?,?,?,?,? FROM agents WHERE id=? AND workspace=?
        AND (? IS NULL OR EXISTS(SELECT 1 FROM tasks WHERE agent=agents.id AND id=?))`,
        [id,attempt,signature,now,now,kind,title,body,JSON.stringify(options),recommended,task,agent,this.workspace,task,task]);
      if (!result.changes) throw new Error("Item target unavailable");
      return {item_id:id,duplicate:false};
    })();
  }

  decide(input:ItemDecision,now=Date.now()) {
    const {id,agent,revision,action}=input;
    this.db.transaction(()=>{
      const item=this.db.query<Pick<InboxItem,"kind">, [string,string,string,number]>(`SELECT item.kind ${scope}
        AND item.agent=?2 AND item.id=?3 AND item.revision=?4 AND item.status='open'`).get(this.workspace,agent,id,revision);
      if (!item) throw new Error(changed);
      const answer=answerFor(item.kind,input);
      const event=item.kind==="question" || action==="accept" ? crypto.randomUUID() : null;
      const update=this.db.run<[string,string|null,number,string|null,string,string,number]>(`UPDATE agent_items SET status=?,answer=?,updated=?,revision=revision+1,responseEvent=?
        WHERE id=? AND agent=? AND revision=? AND status='open'`,[action==="dismiss" ? "dismissed" : "done",answer,now,event,id,agent,revision]);
      if (!update.changes) throw new Error(changed);
      if (event) recordAgentEvent(this.db,event,agent,"reply",now);
    })();
  }
}
