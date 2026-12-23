import { acceptsSender, type IntakeRule } from "../../contract/intake";
import type { MessageFacts } from "./message";

export class IntakeEvidence {
  private readonly listed=new Set<string>();
  private readonly messages=new Map<string,MessageFacts>();
  private readonly aliases=new Map<string,string|null>();
  private readonly disputedLinks=new Set<string>();

  constructor(private rule:IntakeRule) {}

  get count() { return this.listed.size; }

  observe(message:MessageFacts,listed:boolean) {
    const {key,alias,sender,url}=message;
    if (listed) this.listed.add(key);
    if (alias) {
      const previous=this.aliases.get(alias);
      this.aliases.set(alias,previous===undefined || previous===key ? key : null);
    }
    const prior=this.messages.get(key);
    const conflict=prior?.sender!==undefined && sender!==undefined && prior.sender!==sender;
    if (url && prior?.url && url!==prior.url) this.disputedLinks.add(key);
    this.messages.set(key,{key,sender:conflict || sender===null ? null : sender ?? prior?.sender,
      url:this.disputedLinks.has(key) ? undefined : url ?? prior?.url});
  }

  complete() {
    for (const key of this.listed) {
      const sender=this.messages.get(key)?.sender;
      if (sender===null || !sender && !acceptsSender(this.rule,undefined)) return false;
    }
    return true;
  }

  resolve(identity:string,claimedSender?:string) {
    const key=this.aliases.has(identity) ? this.aliases.get(identity) : identity;
    if (!key || !this.listed.has(key)) return;
    const message=this.messages.get(key);
    if (!message || message.sender===null || !acceptsSender(this.rule,message.sender)) return;
    if (message.sender && claimedSender!==undefined && claimedSender!==message.sender) return;
    return message;
  }
}
