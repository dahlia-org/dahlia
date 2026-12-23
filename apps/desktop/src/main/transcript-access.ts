import type { Store } from "../storage/store";
import type { FeedPosition, FeedRange } from "../storage/transcript-feed";
import { elapsedRange, type Args } from "./tool-input";

const invalid="invalid_transcript_after";
const changed="transcript_changed_refetch_without_after";

function number(value:unknown,min=0,max=Number.MAX_SAFE_INTEGER) {
  if (typeof value!=="number" || !Number.isSafeInteger(value) || value<min || value>max) throw new Error("Invalid range");
  return value;
}

function decode(token:unknown,scope:string):FeedPosition | undefined {
  if (token===undefined) return;
  if (typeof token!=="string" || token.length>512 || !/^[\w-]+$/.test(token)) throw new Error(invalid);
  const bytes=Buffer.from(token,"base64url");
  const parsed=JSON.parse(bytes.toString());
  if (bytes.toString("base64url")!==token || parsed.scope!==scope || typeof parsed.digest!=="string" ||
      !/^[a-f0-9]{64}$/.test(parsed.digest)) throw new Error(invalid);
  return {count:number(parsed.count),digest:parsed.digest};
}

export function pause(signal:AbortSignal) {
  return new Promise<void>(resolve=>{
    const done=()=>{clearTimeout(timer);signal.removeEventListener("abort",done);resolve();};
    const timer=setTimeout(done,300);
    signal.addEventListener("abort",done,{once:true});
    if (signal.aborted) done();
  });
}

export async function readTranscript(store: Pick<Store,"feed"|"preferences">,args:Args,signal:AbortSignal) {
  const {meeting_id,workspace_id,wait=false,after,cursor}=args;
  if (typeof meeting_id!=="string" || typeof wait!=="boolean" || (after!==undefined && cursor!==undefined) ||
      args.ordinal!==undefined || args.offset!==undefined) throw new Error("Invalid arguments");
  const {elapsedFrom, elapsedUntil} = elapsedRange(args);
  const range:FeedRange={order:"time",from:elapsedFrom ?? 0,to:elapsedUntil ?? null};
  const limit=number(args.limit===undefined ? 200 : args.limit,1,500);
  const failure=(text:string)=>({isError:true,content:[{type:"text",text}]});
  const deadline=performance.now()+(wait ? 25_000 : 0);
  let prior:string | undefined, page;
  for (;;) {
    signal.throwIfAborted();
    if (store.preferences.read().mcp==="off") return failure("Local MCP disabled");
    const snapshot=store.feed.snapshot(meeting_id);
    if (!snapshot || (workspace_id!==undefined && workspace_id!==snapshot.workspace)) return failure("Meeting unavailable");
    const scope=JSON.stringify([snapshot.workspace,meeting_id,range.from,range.to]);
    if (!page || prior!==snapshot.version) {
      let position;
      try { position=decode(after===undefined ? cursor : after,scope); } catch { return failure(invalid); }
      page=store.feed.page(snapshot,range,limit,position);
      if (!page.resumed) return failure(changed);
      prior=snapshot.version;
    }
    if (page.segments.length || performance.now()>=deadline) {
      const token=Buffer.from(JSON.stringify({scope,...page.position})).toString("base64url");
      const workspace = {id:snapshot.workspace, name:"Personal"};
      const segments = page.segments.map(segment => ({...segment, id:segment.segment_id}));
      const data={workspace,workspace_id:snapshot.workspace,meeting_id,segments,next_after:token,next_cursor:page.more ? token : null};
      return {content:[{type:"text",text:JSON.stringify(data)}]};
    }
    await pause(signal);
  }
}
