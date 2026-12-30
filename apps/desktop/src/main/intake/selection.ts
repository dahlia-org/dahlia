import { intakeKind } from "../../contract/gateway";
import { acceptsSender, intakeLimit, type IntakeSource } from "../../contract/intake";
import type { ReadObservation, ToolAccess } from "../../contract/provider";
import type { IntakeItem } from "../../storage/intake-items";
import { instant, string, term, text, tool, validCall } from "../tool-input";
import { IntakeEvidence } from "./evidence";
import { listings, messageFacts } from "./listings";
import { record } from "./message";
import { IntakePages } from "./pages";

const fields={key:text,topic:text,sender:text,note:text,ref:{type:"object"},url:text,occurred_at:text};
const itemSchema={type:"object",properties:fields,required:["key","note"],additionalProperties:false};
const definitions=[tool("event_record","Record only new messages matching the selection criteria. Use the stable message ID as key, sender address, conversation ID as topic, ID fields in ref, ISO 8601 occurred_at and a note of at most 500 characters. Omit links.",
  {items:{type:"array",items:itemSchema,minItems:1,maxItems:100}})];

export class IntakeSelection implements ToolAccess {
  readonly definitions=definitions;
  private readonly pages=new IntakePages();
  private readonly evidence:IntakeEvidence;
  private readonly selected=new Map<string,{identity:string;sender?:string;item:IntakeItem}>();
  private failed=false;
  private rejected=false;
  private read=false;

  constructor(private source:IntakeSource,private recorded:(key:string)=>boolean,private verify:()=>void,
    private log?:(name:string,observation:ReadObservation)=>void) {
    this.evidence=new IntakeEvidence(source.rule);
  }

  observe(name:string,read:ReadObservation) {
    this.verify();
    if (read.failed!==false || !record(read.result) || read.result.isError || !record(read.input)) {
      this.failed=true;
      this.log?.(name,{...read,failed:true});
      return;
    }
    this.log?.(name,read);
    const kind=intakeKind(this.source.connection.service);
    let recognized=false;
    for (const result of listings(read.result,kind,read.input)) {
      if (!result) { this.failed=true; continue; }
      recognized=true;
      if (!("items" in result)) { this.evidence.observe(result,false); continue; }
      this.read=true;
      this.pages.observe(name,read.input,result.data,result.csv);
      for (const entry of result.items) {
        const facts=messageFacts(entry,kind,read.input);
        if (facts) this.evidence.observe(facts,true);
        else this.failed=true;
      }
    }
    if (!recognized) this.failed=true;
  }

  private parse(value:unknown) {
    if (!record(value) || Object.keys(value).some(key=>!Object.hasOwn(fields,key))) throw new Error();
    const identity=term(value.key),note=string(value.note).trim();
    if (!identity || !note || Array.from(note).length>500 || !acceptsSender(this.source.rule,value.sender)) throw new Error();
    const sender=term(value.sender)?.toLowerCase();
    const facts=this.evidence.resolve(identity,sender);
    if (!facts) throw new Error();
    const reference=JSON.stringify(value.ref);
    if (reference && (!record(value.ref) || reference.length>4096)) throw new Error();
    const occurred=value.occurred_at===undefined ? Date.now() : instant(value.occurred_at);
    const url=value.url===undefined || value.url===facts.url ? facts.url : undefined;
    return {identity,sender,item:{key:facts.key,note,topic:term(value.topic),occurred,reference,url}};
  }

  execute(name:string,args:unknown) {
    this.verify();
    const result=this.select(name,args);
    if (name==="event_record") this.log?.(name,{input:args,result,failed:"error" in result});
    return JSON.stringify(result);
  }

  private select(name:string,args:unknown) {
    try {
      if (!this.read || !validCall(definitions,name,args) || !Array.isArray(args.items) || !args.items.length || args.items.length>100) throw new Error();
      const items=args.items.map(value=>this.parse(value));
      const before=this.selected.size;
      for (const candidate of items) {
        if (this.selected.size===intakeLimit) break;
        const {key}=candidate.item;
        if (!this.selected.has(key) && !this.recorded(key)) this.selected.set(key,candidate);
      }
      return {added:this.selected.size-before,limit_reached:this.selected.size===intakeLimit};
    } catch {
      this.rejected=true;
      return {error:"Batch rejected. Check the read, sender filter, IDs, timestamps and note length."};
    }
  }

  outcome(response:string) {
    const items:IntakeItem[]=[];
    for (const {identity,item,sender} of this.selected.values()) {
      const facts=this.evidence.resolve(identity,sender);
      if (facts?.key===item.key) items.push({...item,url:facts.url===item.url ? item.url : undefined});
    }
    const incomplete=this.rejected || items.length!==this.selected.size || !this.pages.complete() || !this.evidence.complete();
    const status=!this.read || this.failed ? "failed" : incomplete ? "incomplete" : "success";
    return {items,observed:this.evidence.count,status,response} as const;
  }
}
