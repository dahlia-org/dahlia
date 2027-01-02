import { Show } from "solid-js";
import type { ChatHit, ChatSearch } from "../../contract/assistant";
import type { ChatClient } from "../../contract/chat-window";
import { highlight } from "../Highlight";

export function ChatLabel(props:{title:string;hit?:ChatHit}) {
  return <span class="chat-result-label">
    <bdi>{highlight(props.title,props.hit?.position ? undefined : props.hit?.matchText)}</bdi>
    <Show when={!!props.hit?.position && props.hit.excerpt}>{text=><span>{highlight(text(),props.hit?.matchText)}</span>}</Show>
  </span>;
}

export async function chatHits(api:Pick<ChatClient,"searchChats">,filter:ChatSearch,previous:ChatHit[],offset:number) {
  const page=await api.searchChats({...filter,offset});
  const items=new Map(previous.map(item=>[item.thread,item]));
  for (const item of page.items) if (!items.has(item.thread)) items.set(item.thread,item);
  return {items:[...items.values()],more:page.more && page.items.length>0,offset:offset+page.items.length};
}
