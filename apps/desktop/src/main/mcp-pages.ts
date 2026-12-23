import type { ExternalAccess } from "../contract/provider";
import type { ServiceSelection } from "../contract/gateway";
import type { ToolReviews } from "./tool-reviews";

function browserPage(address:unknown) {
  if (typeof address!=="string" || address.length>8192 || !URL.canParse(address)) return;
  const url=new URL(address);
  if (url.username || url.password || url.href!==address) return;
  const loopback=["localhost","127.0.0.1","[::1]"].includes(url.hostname);
  if (url.protocol==="https:" || (url.protocol==="http:" && loopback)) return url.href;
}

export function mcpPages({host,service}:ServiceSelection,reviews:ToolReviews,turn:AbortSignal,
  validate:()=>void,open:(url:string)=>boolean):NonNullable<ExternalAccess["page"]> {
  const approved=new Map<string,string>();
  const opened=new Map<string,string>();
  turn.addEventListener("abort",()=>{ approved.clear(); opened.clear(); },{once:true});
  return async (action,args,signal)=>{
    if (turn.aborted || signal.aborted || !args || typeof args!=="object") return false;
    const {url:address,message="",ticket}=args as Record<string,unknown>;
    const url=browserPage(address);
    if (!url || typeof message!=="string" || message.length>8192) return false;
    if (typeof ticket!=="string" || !ticket || ticket.length>64) return false;
    validate();
    if (action==="finished") {
      if (opened.get(ticket)!==url) return false;
      opened.delete(ticket);
      if (!await reviews.ask({kind:"mcpPage",action,host,service,url,message:""},undefined,signal)) return false;
      if (turn.aborted || signal.aborted) return false;
      validate();
      return true;
    }
    if (action==="launch") {
      const expected=approved.get(ticket);
      approved.delete(ticket);
      if (expected!==url || !open(url)) return false;
      if (opened.size>=8) opened.delete(opened.keys().next().value!);
      opened.set(ticket,url);
      return true;
    }
    if (action!=="open" || approved.has(ticket) || opened.has(ticket)) return false;
    if (!await reviews.ask({kind:"mcpPage",action,host,service,url,message},undefined,signal)) return false;
    if (turn.aborted || signal.aborted || approved.size>=8 || approved.has(ticket) || opened.has(ticket)) return false;
    validate();
    approved.set(ticket,url);
    return true;
  };
}
