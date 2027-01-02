import { chatKey, type ChatAddress } from "../contract/chat-queue";
import type { ChatLocation } from "../contract/chat-window";

export type ChatWindowHandle={
  show:(revealMatch:boolean)=>void;close:()=>void;
  prepareReclaim:(key:string)=>Promise<boolean>;cancelReclaim:()=>void;
};

export class ChatWindowIndex<Handle extends ChatWindowHandle> {
  private byChat=new Map<string,Handle>();
  private locations=new Map<Handle,ChatLocation>();
  private reclaiming=new Set<Handle>();

  constructor(private changed:()=>void,private currentThread?:(agent:string)=>string) {}

  resolve(location:ChatLocation) {
    if (location.scope!=="agent" || !this.currentThread) return location;
    const blank={id:location.id,scope:location.scope,thread:""};
    const handle=this.byChat.get(chatKey(blank));
    if (location.thread && !handle) return location;
    const thread=this.currentThread(location.id);
    if (!thread) return location;
    // A detached editor can predate the first automatic Bot turn.
    if (handle) {
      const home={...this.location(handle),thread};
      this.byChat.delete(chatKey(blank));
      this.byChat.set(chatKey(home),handle);
      this.locations.set(handle,home);
    }
    return location.thread ? location : {...location,thread};
  }

  has(location:ChatLocation) {return this.byChat.has(chatKey(this.resolve(location)));}

  entries() {return this.locations.entries();}
  list() {return Array.from(this.locations.values(),location=>this.resolve(location));}

  location(handle:Handle) {
    const location=this.locations.get(handle);
    if (!location) throw new Error("会話のウィンドウは閉じられました。");
    return location;
  }

  focus(location:ChatLocation) {
    location=this.resolve(location);
    const existing=this.byChat.get(chatKey(location));
    if (!existing) return false;
    const revealMatch=location.position!==undefined;
    if (revealMatch) this.locations.set(existing,location);
    existing.show(revealMatch);
    return true;
  }

  select(handle:Handle,location:ChatLocation) {
    location=this.resolve(location);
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

  async reclaim(address:ChatAddress) {
    const key=chatKey(this.resolve(address));
    const handle=this.byChat.get(key);
    if (!handle) return;
    const busy="チャットの処理または編集を終えてから移動してください。";
    if (this.reclaiming.has(handle)) throw Error(busy);
    const location=this.location(handle);
    this.reclaiming.add(handle);
    try {
      const ready=await handle.prepareReclaim(key);
      if (this.locations.get(handle)!==location) throw Error(busy);
      if (!ready) {handle.show(false);throw Error(busy);}
      handle.close();
      this.closed(handle);
    } catch (error) {
      if (this.locations.has(handle)) handle.cancelReclaim();
      throw error;
    } finally {
      this.reclaiming.delete(handle);
    }
  }
}
