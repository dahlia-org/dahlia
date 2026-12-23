import type { Args } from "../tool-input";
import { record } from "./message";

function canonical(value:unknown):unknown {
  if (Array.isArray(value)) return value.map(canonical);
  if (!record(value)) return value;
  return Object.fromEntries(Object.keys(value).sort().map(key=>[key,canonical(value[key])]));
}

function request(name:string,input:Args) {
  return JSON.stringify([name,canonical(input)]);
}

export class IntakePages {
  private roots=new Set<string>();
  private next=new Map<string,string|null>();
  private invalid=false;

  observe(name:string,args:Args,data:Args,csv:boolean) {
    const nested=record(data.response_metadata) ? data.response_metadata : {};
    const matches=record(data.messages) ? data.messages : {};
    const token=data.nextCursor ?? data.next_cursor ?? nested.next_cursor ?? matches.next_cursor ?? data.nextPageToken;
    const hasMore=data.has_more ?? matches.has_more ?? data.hasMore;
    const field=data.nextPageToken!==undefined || args.pageToken!==undefined ? "pageToken" : "cursor";
    if (token!=null && typeof token!=="string" || hasMore!==undefined && typeof hasMore!=="boolean" || hasMore===true && !token ||
        data["@odata.nextLink"] || data.next_page_token) this.invalid=true;
    const input={...args};
    if (input[field]==="" || input[field]===null) delete input[field];
    const clearsLimit=csv && /(?:^|__)conversations_(history|replies)$/.test(name);
    if (clearsLimit && input[field] && input.limit==="") delete input.limit;
    const current=request(name,input);
    if (input[field]===undefined) this.roots.add(current);
    if (clearsLimit) delete input.limit;
    const following=token ? request(name,{...input,[field]:token}) : null;
    if (this.next.has(current) && this.next.get(current)!==following) this.invalid=true;
    this.next.set(current,following);
  }

  complete() {
    if (this.invalid || !this.roots.size) return false;
    const visited=new Set<string>();
    for (const root of this.roots) {
      const path=new Set<string>();
      let key:string|null=root;
      while (key) {
        if (path.has(key) || !this.next.has(key)) return false;
        if (visited.has(key)) break;
        visited.add(key);
        path.add(key);
        key=this.next.get(key)!;
      }
    }
    return visited.size===this.next.size;
  }
}
