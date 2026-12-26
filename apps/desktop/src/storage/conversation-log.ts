import { storageId, type InputId, type ThreadId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatCompaction, DisplayMessage, Message } from "../contract/assistant";
import type { ThreadRunState } from "../contract/thread-runs";
import { helpersByMessage } from "./delegations";
import { workByMessage } from "./chat-work";
import { requestsByMessage } from "./thread-run-queries";

const displayPageSize=40;
const modelHistoryLimit=40;
const referenceMessageLimit=40;
const referenceCharacterLimit=80_000;

type Entry = Omit<Message,"steer"|"compaction"> & {
  position:number; fresh_session:number; steer:number; image_group:string|null; image_count:number;
  compaction:string|null; unread_reply:string|null;
  noticeSource:string|null; noticeStatus:ThreadRunState|null; noticeFinished:number|null;
};

function compactionValue(value: unknown): ChatCompaction | undefined {
  if (!value || typeof value !== "object" || !("summary" in value && "before" in value && "after" in value)) return;
  const {summary,before,after} = value;
  if (typeof summary !== "string" || !summary.trim() || summary.length > 12000 ||
      typeof before !== "number" || typeof after !== "number" || !Number.isSafeInteger(before) ||
      !Number.isSafeInteger(after) || after < 1 || before <= after) return;
  return {summary,before,after};
}

function readCompaction(raw: string | null) {
  if (raw === null) return;
  try { return compactionValue(JSON.parse(raw)); }
  catch { return; }
}

export function conversationPage(db:Database, thread:string|undefined, before:number) {
  const page = thread ? db.query<Entry, [InputId<"thread">,number]>(`SELECT messages.rowid AS position,role,body,messages.created,agent_turn AS agentTurn,thread_origin AS threadOrigin,fresh_session,steer,image_group,compaction,unread_reply,
    (SELECT max(created) FROM chat_restart_events e WHERE e.thread=messages.thread AND e.position=messages.rowid) restarted,
    notice.status noticeStatus,notice.finished noticeFinished,
    CASE WHEN thread_origin='notice' THEN (SELECT t.title FROM threads t WHERE t.id=notice.destination AND t.archived=0
      AND NOT EXISTS(SELECT 1 FROM meeting_info WHERE meeting=t.meeting AND trashed=1)) END noticeSource,
    CASE WHEN image_group IS NOT NULL THEN (SELECT count(*) FROM chat_images i WHERE i.image_group=messages.image_group) ELSE 0 END AS image_count
    FROM messages LEFT JOIN thread_runs notice ON thread_origin='notice' AND notice.id=messages.thread_run AND notice.parent=messages.thread
    WHERE thread=? AND messages.rowid<? ORDER BY messages.rowid DESC LIMIT ${displayPageSize+1}`).all(thread,before) : [];
  const visible=page.slice(0,displayPageSize).reverse();
  const positions=visible.map(row=>row.position);
  const requests=thread && requestsByMessage(db,thread,positions);
  const helpers=thread && helpersByMessage(db,thread,positions);
  const work=thread && workByMessage(db,thread,positions);
  const index=visible.findIndex(row=>row.unread_reply!==null);
  const attempt=visible[index]?.unread_reply;
  const visibleReply=attempt ? {index,attempt} : undefined;
  const messages = visible.map((row):DisplayMessage=>{
    const {position,role,body,created,agentTurn,threadOrigin,noticeSource,noticeStatus,noticeFinished,fresh_session,steer,image_group,image_count,compaction,restarted}=row;
    const item:DisplayMessage = {role,body,created};
    const attempts=work && work.get(position);
    if (attempts) item.work=attempts;
    const group=requests && requests.get(position);
    if (group) item.requests=group;
    const tasks=helpers && helpers.get(position);
    if (tasks) item.helpers=tasks;
    if (agentTurn) item.agentTurn=agentTurn;
    if (threadOrigin) item.threadOrigin=threadOrigin;
    if (noticeStatus) item.notice={source:noticeSource ?? undefined,status:noticeStatus,finished:noticeFinished};
    if (fresh_session) item.freshSession=true;
    if (restarted) item.restarted=restarted;
    if (steer && role==="user") item.steer=true;
    if (image_group && image_count) item.images={group:image_group,count:image_count};
    const recap=readCompaction(compaction);
    if (recap) item.compaction=recap;
    return item;
  });
  const newer=thread && before!==Number.MAX_SAFE_INTEGER ? db.query<{position:number}, [InputId<"thread">,number]>(`SELECT rowid position FROM messages WHERE thread=? AND rowid>=? ORDER BY rowid LIMIT ${displayPageSize}`).all(thread,before) : [];
  const end=newer.at(-1)?.position;
  return {messages,visibleReply,before:page.length>displayPageSize ? page[displayPageSize-1].position : undefined,last:page[0]?.position,nextBefore:end && end+1};
}

export function saveChatImages(db:Database, thread:string, position:number, images:Uint8Array[]) {
  const group = crypto.randomUUID();
  if (!db.run<[string|null,InputId<"thread">,number]>("UPDATE messages SET image_group=? WHERE thread=? AND rowid=? AND role='user' AND image_group IS NULL",[group,thread,position]).changes) {
    throw new Error("添付先の質問を確認してください。");
  }
  const insert = db.query<never, [string,number|null,Uint8Array]>("INSERT INTO chat_images(image_group,ordinal,jpeg) VALUES(?,?,?)");
  images.forEach((bytes,index)=>insert.run(group,index,bytes));
}

export function referenceTurns(db:Database,thread:string,position?:number) {
  if (position!==undefined && (!Number.isSafeInteger(position) || position<1)) throw new Error("参照先の発言を確認してください。");
  const until=position ?? Number.MAX_SAFE_INTEGER;
  const rows=db.query<Message & {position:number}, [InputId<"thread">,number]>(`
    SELECT rowid position,role,substr(body,1,${referenceCharacterLimit+1}) body,created,agent_turn AS agentTurn,thread_origin AS threadOrigin FROM messages
    WHERE thread=?1 AND rowid<=?2 AND rowid>=coalesce((SELECT rowid FROM messages
      WHERE thread=?1 AND fresh_session=1 AND rowid<=?2 ORDER BY rowid DESC LIMIT 1),0)
    ORDER BY rowid DESC LIMIT ${referenceMessageLimit+1}`).iterate(thread,until);
  let end:{position:number;created:number}|undefined;
  const turns:string[]=[];
  let remaining=referenceCharacterLimit;
  let limited=false;
  for (const row of rows) {
    end ??= row;
    if (turns.length===referenceMessageLimit) { limited=true;break; }
    const label=row.threadOrigin==="request" ? "Other chat request" : row.threadOrigin==="answer" ? "Other chat answer" :
      row.threadOrigin==="notice" ? "Other chat notification" : row.role==="user" ? "User" : row.agentTurn==="notice" ? "Agent notification" : "Assistant";
    const line=`${label}: ${row.body}`;
    if (line.length>remaining) {
      limited=true;
      if (!turns.length) turns.push(line.slice(0,remaining-1).replace(/[\uD800-\uDBFF]$/,"")+"…");
      break;
    }
    turns.push(line);
    remaining-=line.length+2;
  }
  if (!end || position!==undefined && end.position!==position) throw new Error("参照先の発言を確認してください。");
  return {date:new Date(end.created).toISOString(),body:turns.reverse().join("\n\n"),count:turns.length,limited,through:end.position};
}

export function sessionHistory(db:Database, thread:string, before:number) {
  return db.query<Message, [InputId<"thread">,number,InputId<"thread">,number]>(`SELECT role,body,created FROM messages
    WHERE thread=? AND agent_turn IS NOT 'notice' AND thread_origin IS NULL AND rowid<? AND rowid>=coalesce((SELECT rowid FROM messages
      WHERE thread=? AND fresh_session=1 AND rowid<=? ORDER BY rowid DESC LIMIT 1),0)
    ORDER BY rowid DESC LIMIT ${modelHistoryLimit}`).all(thread,before,thread,before).reverse();
}

export function sessionContext(db:Database,thread:InputId<"thread">,before:number) {
  const id=storageId("thread",thread);
  const boundaries=db.query<{position:number; fresh_session:number; compaction:string|null}, [ThreadId,number]>(`
    SELECT rowid AS position,fresh_session,compaction FROM messages
    WHERE thread=? AND rowid<=? AND (fresh_session=1 OR compaction IS NOT NULL)
    ORDER BY rowid DESC LIMIT 1`);
  let boundary=boundaries.get(id,before);
  let recap=readCompaction(boundary?.compaction ?? null);
  while (boundary && !boundary.fresh_session && !recap) {
    boundary=boundaries.get(id,boundary.position-1);
    recap=readCompaction(boundary?.compaction ?? null);
  }
  const first=boundary ? boundary.position+Number(!!recap) : 0;
  const rows=db.query<Pick<Message,"role"|"body"|"created"> & {agentTurn:Message["agentTurn"]|null;threadOrigin:Message["threadOrigin"]|null}, [InputId<"thread">,number,number]>(`
    SELECT role,body,created,agent_turn AS agentTurn,thread_origin AS threadOrigin FROM messages WHERE thread=?1 AND rowid>=?2 AND rowid<?3
    AND ((agent_turn IS NOT 'notice' AND thread_origin IS NOT 'notice') OR rowid=(SELECT max(rowid) FROM messages
      WHERE thread=?1 AND rowid>=?2 AND rowid<?3 AND (agent_turn='notice' OR thread_origin='notice')))
    ORDER BY rowid DESC LIMIT ${modelHistoryLimit+1}`).all(thread,first,before);
  const notice=rows.findIndex(row=>row.agentTurn==="notice" || row.threadOrigin==="notice");
  if (rows.length>modelHistoryLimit && (notice<0 || notice===modelHistoryLimit)) rows.pop();
  const history=rows.reverse().map(({agentTurn,threadOrigin,...message}):Message=>
    agentTurn ? {...message,agentTurn} : threadOrigin ? {...message,threadOrigin} : message);
  return {history,recap:recap?.summary};
}

export function saveCompaction(db:Database,thread:string,position:number,result:ChatCompaction) {
  const recap=compactionValue(result);
  if (!recap) throw new Error("会話の要約を保存できません。");
  const updated=db.run<[string|null,InputId<"thread">,number,InputId<"thread">,number]>(`UPDATE messages SET compaction=? WHERE thread=? AND rowid=? AND role='assistant' AND compaction IS NULL
    AND NOT EXISTS (SELECT 1 FROM messages WHERE thread=? AND rowid>?)`,[JSON.stringify(recap),thread,position,thread,position]);
  if (!updated.changes) throw new Error("会話が更新されました。圧縮をやり直してください。");
}
