import { gatewayHost, serviceName, type ServiceSelection } from "../contract/gateway";
import { escapeDirection, type ReviewFallback, type ToolProposal, type ToolReview } from "../contract/tool-review";
import type { ActionReviewer, ExternalAccess, RegisterReviewer, ReviewVerdict } from "../contract/provider";
import { reviewAction, type ApprovalPolicy } from "./chat-approval";

const maxReviewBytes=4*1024*1024;
const maxReviews=8;

export function declinedAction(reason="Declined. Do not retry.") {
  return {success:false,approval:"declined",error:reason} as const;
}

function reviewSnapshot(details:ToolProposal):ToolProposal|undefined {
  try {
    const serialized=JSON.stringify(details);
    if (serialized.length>maxReviewBytes) return;
    const escaped=serialized.replace(/\p{Bidi_Control}/gu,unit=>`\\${escapeDirection(unit)}`);
    if (Buffer.byteLength(escaped)>maxReviewBytes) return;
    return JSON.parse(escaped);
  } catch { return; }
}

export class ToolReviews {
  private pending = new Map<string,{request:ToolReview; resolve:(allow:boolean)=>void}>();
  private active=0;
  private blocked=false;
  private reviewer?:ActionReviewer;
  policy?:ApprovalPolicy;
  readonly registerReviewer:RegisterReviewer=reviewer=>{ this.reviewer=reviewer; };

  get reviewing() { return this.active>0 && !this.signal.aborted; }
  get needsDecision() {
    const first=this.pending.values().next().value;
    return !!first && first.request.kind!=="workerWait" && !this.signal.aborted;
  }
  private get full() { return this.pending.size+this.active>=maxReviews; }

  private block() {
    this.blocked=true;
    return false;
  }

  constructor(private signal:AbortSignal, private changed:()=>void,private interactive=true) {
    signal.addEventListener("abort",()=>{
      for (const entry of this.pending.values()) entry.resolve(false);
      this.pending.clear();
    },{once:true});
  }

  get current() {
    const request=this.pending.values().next().value?.request;
    if (!request) return;
    const snapshot=structuredClone(request);
    if (this.pending.size>1) snapshot.remainingReviews=this.pending.size-1;
    return snapshot;
  }

  waiting({title}:{title:string},deadline:number,stop:()=>void) {
    this.signal.throwIfAborted();
    if (this.full) throw new Error("Too many pending decisions");
    const id=crypto.randomUUID();
    this.pending.set(id,{request:{id,kind:"workerWait",item:{title},deadline},resolve:stop});
    this.changed();
    return ()=>{ if (this.pending.delete(id)) this.changed(); };
  }

  external(selection:ServiceSelection):ExternalAccess {
    const host=gatewayHost(selection.host);
    const service=serviceName(selection.service);
    return {host,service,review:async (name,args,denied)=>{
      if (typeof name!=="string" || !name.trim() || name.length>256 || !args || typeof args!=="object" || Array.isArray(args)) return this.block();
      let body:string;
      try { body=JSON.stringify(args,null,2).replace(/\p{Bidi_Control}/gu,escapeDirection); }
      catch { return this.block(); }
      if (!body.startsWith("{") || body.length>maxReviewBytes) return this.block();
      return this.ask({kind:"external",owner:"Pi",name,arguments:body,host,service},denied);
    }};
  }

  private async evaluate(action:NonNullable<ReturnType<typeof reviewAction>>,policy:ApprovalPolicy):Promise<ReviewVerdict> {
    let settings;
    try { settings=policy.settings(); }
    catch { return {decision:"ask",cause:"unavailable"}; }
    if (!settings) return {decision:"ask",cause:"unconfigured"};
    const {model,triageHost}=settings;
    const interrupted=Promise.withResolvers<ReviewVerdict>();
    const abort=()=>interrupted.resolve({decision:"ask",cause:"unavailable"});
    this.signal.addEventListener("abort",abort,{once:true});
    this.active++;
    this.changed();
    try {
      this.signal.throwIfAborted();
      const request={...action,model,...(!this.blocked && triageHost ? {triageHost} : {})};
      return await Promise.race([this.reviewer!(request),interrupted.promise]);
    } catch { return {decision:"ask",cause:"unavailable"}; }
    finally {
      this.signal.removeEventListener("abort",abort);
      this.active--;
      if (!this.signal.aborted) this.changed();
    }
  }

  async ask(details:ToolProposal,denied?:(reason:string)=>void,revoked?:AbortSignal) {
    if (this.signal.aborted || revoked?.aborted || this.full) return this.block();
    const snapshot=reviewSnapshot(details);
    if (!snapshot) return this.block();
    const policy=this.policy;
    const mode=policy?.mode();
    const action=policy && reviewAction(details);
    let fallback:ReviewFallback|undefined;
    if (policy && action) {
      policy.validate();
      if (mode==="fullAccess") return true;
      if (mode==="autoReview") {
        const verdict=this.reviewer ? await this.evaluate(action,policy) : {decision:"ask",cause:"unavailable"} as const;
        if (this.signal.aborted) return false;
        policy.validate();
        if (verdict.decision==="allow") return true;
        if (verdict.decision==="deny") {
          this.blocked=true;
          denied?.(verdict.reason);
          return false;
        }
        fallback=verdict.cause;
      }
    }
    if (!this.interactive) {
      denied?.("Manual approval required. Ask the user in chat.");
      return this.block();
    }
    if (this.signal.aborted || this.full) return this.block();
    const id=crypto.randomUUID();
    const withdraw=()=>{
      const entry=this.pending.get(id);
      if (!entry) return;
      this.pending.delete(id);
      entry.resolve(false);
      this.changed();
    };
    const allowed=await new Promise<boolean>(resolve=>{
      this.pending.set(id,{request:{...snapshot,id,...(fallback && {fallback})},resolve});
      revoked?.addEventListener("abort",withdraw,{once:true});
      this.changed();
    }).finally(()=>revoked?.removeEventListener("abort",withdraw));
    if (allowed && action && !this.signal.aborted) policy?.validate();
    return allowed && !this.signal.aborted && !revoked?.aborted;
  }

  decide(id:string,allow:boolean) {
    const entry=this.pending.get(id);
    if (!entry || this.pending.keys().next().value!==id || entry.request.kind==="workerWait" && allow!==false) throw new Error("この確認は終了しました。");
    this.pending.delete(id);
    if (allow!==true && entry.request.kind!=="workerWait") this.blocked=true;
    entry.resolve(allow===true && !this.signal.aborted);
    this.changed();
  }
}
