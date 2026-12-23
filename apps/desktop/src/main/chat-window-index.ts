import { chatKey, type ChatAddress } from "../contract/chat-queue";
import type { ChatLocation } from "../contract/chat-window";

type WindowHandle={show:(revealMatch:boolean)=>void;close:()=>void};

export class ChatWindowIndex<Handle extends WindowHandle> {
  private byChat=new Map<string,Handle>();
  private locations=new Map<Handle,ChatLocation>();

  constructor(private changed:()=>void) {}

  entries() {return this.locations.entries();}
  list() {return Array.from(this.locations.values());}

  location(handle:Handle) {
    const location=this.locations.get(handle);
    if (!location) throw new Error("会話のウィンドウは閉じられました。");
    return location;
  }

  focus(location:ChatLocation) {
    const existing=this.byChat.get(chatKey(location));
    if (!existing) return false;
    const revealMatch=location.position!==undefined;
    if (revealMatch) this.locations.set(existing,location);
    existing.show(revealMatch);
    return true;
  }

  select(handle:Handle,location:ChatLocation) {
    const key=chatKey(location);
    const current=this.byChat.get(key);
    if (current && current!==handle) {this.focus(location);return false;}
    const previous=this.locations.get(handle);
    if (previous) this.byChat.delete(chatKey(previous));
    this.byChat.set(key,handle);
    this.locations.set(handle,location);
    this.changed();
    return true;
  }

  closed(handle:Handle) {
    const location=this.locations.get(handle);
    if (!location) return;
    this.byChat.delete(chatKey(location));
    this.locations.delete(handle);
    this.changed();
  }

  reclaim(address:ChatAddress) {
    const handle=this.byChat.get(chatKey(address));
    if (!handle) return;
    handle.close();
    this.closed(handle);
  }
}
