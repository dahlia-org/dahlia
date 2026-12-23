import type { Connection } from "../platform/local-socket";
import type { Store } from "../storage/store";
import { event, eventMeeting, TranscriptReplay, validEventCursor } from "./transcript-replay";
import { pause } from "./transcript-access";
import type { MCPRequests } from "./mcp-requests";

type TranscriptEventStore = Pick<Store,"feed"|"preferences">;

type RequestID=number|string;
async function stream(store: TranscriptEventStore,connection:Connection,id:RequestID,meeting:string,cursor:string|null,heartbeatMs:number,signal:AbortSignal) {
  let last=0, backoff=0, retryAt=0;
  const replay = new TranscriptReplay(store.feed,meeting,cursor);
  function send(kind:string,body:object) {
    if (signal.aborted) return;
    connection.send(JSON.stringify({jsonrpc:"2.0",method:"notifications/events/"+kind,
      params:{...body,_meta:{"io.modelcontextprotocol/subscriptionId":id}}}));
    last=performance.now();
  }
  while (!signal.aborted) {
    let more=false;
    try {
      if (store.preferences.read().mcp==="off") return send("terminated",{error:{code:-32024,message:"Forbidden"}});
      if (performance.now()>=retryAt) {
        const page = replay.next(100);
        if (!page) return send("terminated",{error:{code:-32023,message:"NotFound"}});
        if (page.active) send("active",{...page.active,heartbeatMs});
        for (const item of page.events) send("event",item);
        cursor = replay.cursor;
        more = page.more;
        backoff=0;
      }
    } catch {
      if (!backoff) send("error",{error:{code:-32000,message:"Unable to read transcript"},cursor});
      backoff=Math.min(30_000,backoff*2 || 1000);
      retryAt=performance.now()+backoff;
    }
    if (performance.now()-last>=heartbeatMs) send("heartbeat",{cursor});
    if (more) await Bun.sleep(5); else await pause(signal);
  }
}

export class TranscriptEvents {
  private count=0;
  constructor(private store: TranscriptEventStore,private requests:MCPRequests) {}

  open(connection:Connection,id:RequestID,params:Record<string,unknown>,error:(code:number,message:string,data?:object)=>string) {
    const {name,arguments:args,cursor=null,heartbeatMs=30000,maxAgeMs}=params;
    if (typeof name!=="string") return error(-32602,"Invalid event");
    if (name!==event.name) return error(-32023,"NotFound",{kind:"event"});
    const meeting = eventMeeting(args);
    if (!meeting || !this.store.feed.snapshot(meeting)) return error(-32602,"Invalid meeting");
    if (!validEventCursor(cursor)) return error(-32602,"Invalid cursor");
    if (cursor && maxAgeMs!=null) return error(-32026,"Unsupported",{feature:"maxAgeMs"});
    if (typeof heartbeatMs!=="number" || !Number.isSafeInteger(heartbeatMs) || heartbeatMs<=0) return error(-32602,"Invalid heartbeat");
    if (this.count>=32) return error(-32025,"Too many subscriptions");
    const request=this.requests.begin(connection,id);
    if (!request) return error(-32602,"Request already exists");
    const {signal,close}=request;
    if (signal.aborted) return;
    this.count++;
    signal.addEventListener("abort",()=>{this.count--;},{once:true});
    void stream(this.store,connection,id,meeting,cursor,Math.min(60000,Math.max(5000,heartbeatMs)),signal)
      .finally(close).catch(()=>{});
  }
}
