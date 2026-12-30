import type { RegisterReviewer, ReviewVerdict } from "../contract/provider";

const unavailable={decision:"ask",cause:"unavailable"} as const;
type ReviewAuth=string|null|undefined|{host:string;service:string;apiKey:string};

function verdictOf(value:unknown):ReviewVerdict {
  if (!value || typeof value!=="object" || !("decision" in value)) return unavailable;
  if (value.decision==="allow") return {decision:"allow"};
  if (value.decision==="deny" && "reason" in value && typeof value.reason==="string" && value.reason.trim()) {
    return {decision:"deny",reason:value.reason};
  }
  if (value.decision==="ask" && "cause" in value && value.cause==="tooLarge") return {decision:"ask",cause:"tooLarge"};
  return unavailable;
}

export class PiReviews {
  private pending=new Map<number,(verdict:ReviewVerdict)=>void>();
  private sequence=0;
  private ended=false;

  constructor(register:RegisterReviewer,send:(message:object)=>void,key:(provider:string,model:string)=>Promise<ReviewAuth>,validate:()=>void,
    triage?:(host:string)=>Promise<string|undefined>) {
    register(async action=>{
      if (this.ended) return unavailable;
      validate();
      const auth=await key(action.model.provider,action.model.model);
      const triageKey=action.triageHost ? await triage?.(action.triageHost).catch(()=>undefined) : undefined;
      if (this.ended) return unavailable;
      validate();
      return new Promise<ReviewVerdict>(resolve=>{
        const reviewRequest=++this.sequence;
        this.pending.set(reviewRequest,resolve);
        try { send({reviewRequest,action,triageKey,...(auth && typeof auth==="object" ? {unity:auth} : {apiKey:auth})}); }
        catch { this.pending.delete(reviewRequest); resolve(unavailable); }
      });
    });
  }

  receive(message:unknown) {
    if (!message || typeof message!=="object" || !("reviewResult" in message)) return false;
    const id=message.reviewResult;
    if (typeof id==="number" && this.pending.has(id)) {
      this.pending.get(id)!(verdictOf("verdict" in message ? message.verdict : undefined));
      this.pending.delete(id);
    }
    return true;
  }

  end() {
    this.ended=true;
    for (const resolve of this.pending.values()) resolve(unavailable);
    this.pending.clear();
  }
}
