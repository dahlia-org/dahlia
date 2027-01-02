import { unattendedModelMissing } from "../contract/agent-model";
import { chatImageLimits } from "../contract/assistant";
import { hasMaterials, isDraftAddress, type ChatDraft, type ChatDraftRequests, type DraftMarker } from "../contract/chat-draft";
import { chatKey, type ChatAddress } from "../contract/chat-queue";
import type { Handlers } from "../contract/request";
import type { WorkspaceChange } from "../contract/workspace";
import type { AssistantStore } from "../storage/assistant";

type Batch={id:string;images:string[];count:number;timer:ReturnType<typeof setTimeout>};
type Entry={address:ChatAddress;draft:ChatDraft;batch?:Batch};

function pendingText(text:ChatDraft["recovery"]) {return !!(text?.prompt || text?.fresh);}

function empty():ChatDraft {return {images:[],references:[]};}

export class ChatDrafts {
  private drafts=new Map<string,Entry>();

  constructor(private prepare:(input:{data:string})=>Promise<string>|string,private changed:(change:WorkspaceChange)=>void,
    private models?:Pick<AssistantStore,"draftModel"|"saveChatModel"|"modelDrafts">) {}

  get pending() {
    return Array.from(this.drafts.values()).some(({draft})=>hasMaterials(draft) || pendingText(draft.recovery));
  }

  private commit(entry:Entry,draft:ChatDraft,notify=true) {
    const {address}=entry;
    const key=chatKey(address);
    entry.draft=draft;
    if (hasMaterials(draft) || draft.error || draft.choice!==undefined || draft.recovery) this.drafts.set(key,entry);
    else this.drafts.delete(key);
    if (notify) this.changed({kind:"chatDraft",target:{id:address.id,scope:address.scope},thread:address.thread});
  }

  private finish(entry:Entry,error?:ChatDraft["error"]) {
    if (entry.batch) clearTimeout(entry.batch.timer);
    entry.batch=undefined;
    this.commit(entry,{...entry.draft,preparing:undefined,error});
  }

  private async append(entry:Entry,id:string,data:string) {
    const {batch}=entry;
    if (!batch || batch.id!==id) return;
    try {
      const jpeg=await this.prepare({data});
      if (entry.batch!==batch) return;
      let bytes=Buffer.byteLength(jpeg,"base64");
      for (const {draft,batch} of this.drafts.values()) {
        for (const image of [...draft.images,...(batch?.images ?? [])]) bytes+=Buffer.byteLength(image,"base64");
      }
      if (bytes>chatImageLimits.totalBytes) return this.finish(entry,"size");
      batch.images.push(jpeg);
      if (batch.images.length===batch.count) {
        entry.draft={...entry.draft,images:[...entry.draft.images,...batch.images]};
        this.finish(entry);
      }
    } catch {
      if (entry.batch===batch) this.finish(entry,"read");
    }
  }

  readonly requests:Handlers<ChatDraftRequests>={
    chatDraftMarkers:target=>{
      const markers=new Map<string,DraftMarker>();
      if (target.scope!=="agent") for (const thread of this.models?.modelDrafts(target) ?? []) markers.set(thread,{thread,attached:false,model:true});
      for (const {address:{id,scope,thread},draft} of this.drafts.values()) {
        if (target.id!==id || target.scope!==scope || scope!=="agent" && !isDraftAddress(thread)) continue;
        const attached=hasMaterials(draft);
        if (attached || draft.recovery) markers.set(thread,{...markers.get(thread),thread,attached,
          temporary:draft.recovery && pendingText(draft.recovery)});
      }
      return [...markers.values()];
    },
    chatDraft:address=>{
      const draft=this.drafts.get(chatKey(address))?.draft ?? empty();
      const choice=address.scope!=="agent" && draft.choice===undefined && isDraftAddress(address.thread) ? this.models?.draftModel(address) : undefined;
      return choice ? {...draft,choice} : draft;
    },
    changeChatDraft:({id,scope,thread,change})=>{
      const address={id,scope,thread};
      const entry:Entry=this.drafts.get(chatKey(address)) ?? {address,draft:empty()};
      const {draft}=entry;
      switch(change.action) {
        case "recovery": {
          // Only failed writes need an empty marker to hide stale local text after sending.
          const text=change.text ?? undefined;
          const badge=pendingText(text);
          const recovery=text?.protectOriginal && !badge ? undefined : text;
          const previous=pendingText(draft.recovery);
          return this.commit(entry,{...draft,recovery},isDraftAddress(thread) && (badge!==previous || !!draft.recovery!==!!recovery));
        }
        case "clear":
          if (isDraftAddress(thread)) this.models?.saveChatModel(address,null);
          if (entry.batch) clearTimeout(entry.batch.timer);
          entry.batch=undefined;
          return this.commit(entry,draft.recovery ? {...empty(),recovery:draft.recovery} : empty());
        case "model":
          if (scope==="agent") throw new Error(unattendedModelMissing);
          this.models?.saveChatModel(address,change.choice);
          if (change.choice && this.models) this.changed({kind:"recentChatModel"});
          return this.commit(entry,{...draft,choice:change.choice});
        case "references":
          if (change.references.length>5) throw new Error("参照は5件までです。");
          return this.commit(entry,{...draft,references:change.references});
        case "dismiss":return this.commit(entry,{...draft,error:undefined});
        case "remove":
          if (!entry.batch) this.commit(entry,{...draft,error:undefined,images:draft.images.filter((_,index)=>index!==change.index)});
          return;
        case "prepare": {
          const {batch,count}=change;
          if (entry.batch || !batch || !Number.isInteger(count) || count<1 || draft.images.length+count>chatImageLimits.count) {
            throw new Error("一度に添付できる画像は10枚までです。");
          }
          const timer=setTimeout(()=>this.finish(entry,"read"),120_000);
          entry.batch={id:batch,count,images:[],timer};
          return this.commit(entry,{...draft,preparing:batch,error:undefined});
        }
        case "append":return this.append(entry,change.batch,change.data);
        case "cancel":if (entry.batch?.id===change.batch) this.finish(entry);
      }
    },
  };
}
