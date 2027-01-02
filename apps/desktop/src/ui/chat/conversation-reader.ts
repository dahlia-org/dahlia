import { chatUpdateLimit, type ChatTarget, type Conversation, type Thread } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import { isDraftAddress } from "../../contract/chat-draft";
import type { WorkspaceChange } from "../../contract/workspace";
import { affectsConversation } from "../workspace-changes";

type Snapshot={thread?:string;before?:number;data:Conversation};

function mergeThreads(current:Thread[],updates:Thread[]) {
  if (!updates.length) return current;
  const changed=new Map(updates.map(row=>[row.id,row]));
  const moved:Thread[]=[];
  const others:Thread[]=[];
  for (const row of current) {
    const next=changed.get(row.id);
    if (next && next.last!==row.last) moved.push(next);
    else others.push(next ?? row);
    changed.delete(row.id);
  }
  moved.push(...changed.values());
  moved.sort((left,right)=>(right.last ?? 0)-(left.last ?? 0));
  return moved.concat(others);
}

export class ConversationReader {
  private previous?:Snapshot;
  private dirty=new Set<string>();
  private generation=0;
  private pageDirty=false;

  constructor(private api:Pick<ChatClient,"conversations"|"refreshChat">,private target:ChatTarget) {}

  invalidate(change?:WorkspaceChange) {
    if (change && change.kind!=="preferences" && !affectsConversation(change,this.target)) return false;
    this.generation++;
    if (!change || change.kind==="preferences") this.pageDirty=true;
    else if ((change.kind==="conversation" || change.kind==="outbox" || change.kind==="chatRead") && change.thread!==undefined) {
      if (!isDraftAddress(change.thread) && this.previous) this.dirty.add(change.thread);
      if (change.kind==="conversation" && (this.previous?.thread===change.thread ||
        change.thread==="" && isDraftAddress(this.previous?.thread))) this.pageDirty=true;
      if (this.dirty.size>chatUpdateLimit) this.previous=undefined;
    } else this.previous=undefined;
    if (!this.previous) this.dirty.clear();
    return true;
  }

  async read(thread?:string,before?:number) {
    const generation=++this.generation;
    const previous=this.previous;
    let data:Conversation;
    if (!previous || thread===undefined) data=await this.api.conversations({...this.target,thread,before});
    else {
      const changed=[...this.dirty];
      const includePage=this.pageDirty || previous.thread!==thread || previous.before!==before;
      const update=await this.api.refreshChat({...this.target,thread,before,changed,includePage});
      if (generation!==this.generation) return;
      if (update.threads.length!==changed.length) data=await this.api.conversations({...this.target,thread,before});
      else data={...update.page ?? previous.data,threads:mergeThreads(previous.data.threads,update.threads),
        agentThread:update.agentThread,atCapacity:update.atCapacity};
    }
    if (generation!==this.generation) return;
    if (previous && previous.thread===thread && isDraftAddress(thread)) data={...data,recentModel:previous.data.recentModel};
    this.previous={thread,before,data};
    this.pageDirty=false;
    this.dirty.clear();
    return data;
  }
}
