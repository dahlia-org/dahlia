import { chatCommand, type Conversation, type Thread } from "../contract/assistant";
import { canAttach, canPromote, chatKey, discard, editWaiting, enqueue, promote, queueStatus,
  type ChatAddress, type ChatQueue, type OutboxCommand, type WaitingEdit } from "../contract/chat-queue";
import { outboxImage } from "./outbox-view";

export type DeliveryState=Pick<Conversation,"running"|"failure"|"atCapacity"|"steerAttempt"|"review"|"accountRevision"> & {selected?:Thread};

function stale():never {
  throw new Error("送信待ちの内容が変更されました。もう一度確認してください。");
}

export function waitingEdit(queue:ChatQueue,{id,token,prompt,references}:WaitingEdit):WaitingEdit {
  if (!queue.editing || queue.editing.id!==id || queue.editing.token!==token) stale();
  const original=queue.items.find(item=>item.id===id)?.request;
  if (!original) stale();
  const retained=original.references?.filter(source=>references?.some(item=>item.digest===source.digest && item.kind===source.kind &&
    item.id===source.id && item.position===source.position));
  return {id,token,prompt,references:retained?.length ? retained : undefined};
}

export function updateQueue(address:ChatAddress,queue:ChatQueue,command:OutboxCommand,data:DeliveryState):ChatQueue {
  const {failure}=data;
  const status=queueStatus(queue,data);
  if (command.action==="pause") return {...queue,paused:true,steerAttempt:undefined};
  if (command.action==="resume") return {...queue,paused:false,skipped:failure?.attempt ?? queue.skipped};
  if (command.action==="add") {
    const {item,attempt,error}=command;
    if (!address.thread || !item.id || !item.request.expected || chatKey(item.request)!==chatKey(address) ||
        queue.items.some(row=>row.id===item.id) || data.selected?.id!==address.thread || data.selected.archived) stale();
    if (!canAttach(queue,item)) throw new Error("待機中の画像が合計25 MiBを超えます。不要な添付を外してください。");
    const next=enqueue(queue,item,status.steeringAvailable && attempt===data.steerAttempt ? attempt : undefined);
    if (error) next.error=error;
    if (failure?.status==="cancelled") next.skipped=failure.attempt;
    return next;
  }
  if (!("id" in command)) return queue;
  const {id}=command;
  const index=queue.items.findIndex(row=>row.id===id);
  if (index<0 || queue.sending===id || queue.editing && (queue.editing.id!==id || !("token" in command) || queue.editing.token!==command.token)) stale();
  const {request}=queue.items[index];
  switch(command.action) {
    case "promote":
      if (status.blocked || !canPromote(queue,index)) stale();
      return promote({...queue,skipped:failure?.attempt ?? queue.skipped},index,status.steerAttempt);
    case "edit": return {...queue,editing:{id,token:crypto.randomUUID(),prompt:request.prompt,references:request.references},steerAttempt:undefined};
    case "cancel":
      if (!queue.editing) stale();
      return {...queue,editing:undefined};
    case "draft": return {...queue,editing:waitingEdit(queue,command)};
    case "remove": return discard(queue,id);
    case "reconfirm": {
      if (index!==0 || !queue.error || !Number.isSafeInteger(command.accountRevision) || command.accountRevision!==data.accountRevision ||
          request.expected.accountRevision===command.accountRevision) stale();
      const expected={...request.expected,accountRevision:command.accountRevision};
      const head={id,request:{...request,expected}};
      return {...queue,items:[head,...queue.items.slice(1)],error:undefined,paused:false,steerAttempt:undefined};
    }
    case "skip":
    case "retry":
      if (index!==0 || !queue.error) stale();
      return command.action==="skip" ? discard(queue,id,true) : {...queue,error:undefined,paused:false};
    case "save": {
      const {prompt,references}=waitingEdit(queue,command);
      if (!prompt.trim() || chatCommand(prompt)!==chatCommand(request.prompt)) stale();
      return editWaiting(queue,id,{prompt,images:request.images,references});
    }
    case "removeImage": {
      const {images}=request;
      if (!images) stale();
      outboxImage(queue,id,command.group,command.index);
      const jpegs=images.jpegs.filter((_,offset)=>offset!==command.index);
      return editWaiting(queue,id,{prompt:request.prompt,images:jpegs.length ? {...images,jpegs} : undefined});
    }
  }
}
