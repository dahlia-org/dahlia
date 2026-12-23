import type { ChatImages } from "../contract/assistant";
import type { ChatQueue, Outbox, OutboxView } from "../contract/chat-queue";

const groups=new WeakMap<ChatImages,string>();

function imageGroup(images:ChatImages) {
  const group=groups.get(images) ?? crypto.randomUUID();
  groups.set(images,group);
  return {group,count:images.jpegs.length};
}

export function outboxView(state?:Outbox):OutboxView {
  if (!state) return {queue:{items:[]}};
  const items=state.queue.items.map(({id,request})=>{
    const {images,...details}=request;
    return {id,request:{...details,images:images && imageGroup(images)}};
  });
  return {...state,queue:{...state.queue,items}};
}

export function outboxImage(queue:ChatQueue|undefined,id:string,group:string,index:number) {
  const images=queue?.items.find(item=>item.id===id)?.request.images;
  if (!images || !group || groups.get(images)!==group || !Number.isSafeInteger(index) || !images.jpegs[index]) {
    throw new Error("送信待ちの内容が変更されました。もう一度確認してください。");
  }
  return images.jpegs[index];
}
