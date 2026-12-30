import { chatCommand, type AssistantRequests, type ChatTarget } from "../contract/assistant";
import { chatKey, discard, queueStatus, type ChatAddress, type Outbox, type OutboxRequests, type WaitingQuestion } from "../contract/chat-queue";
import type { Handlers } from "../contract/request";
import { workerActive } from "../contract/tasks";
import type { WorkspaceChange } from "../contract/workspace";
import { updateQueue, waitingEdit, type DeliveryState } from "./outbox-actions";
import { outboxImage, outboxView } from "./outbox-view";
import { ChatCapacityError } from "./assistant-runs";

type Delivery = Handlers<Pick<AssistantRequests,"steerChat"|"sendChat"|"learn"|"compactChat">>;
type Entry = {address:ChatAddress; state:Outbox};

async function deliver(api:Delivery,{request}:WaitingQuestion,attempt?:string) {
  if (attempt) return api.steerChat({...request,attempt});
  const command=chatCommand(request.prompt);
  if (command==="compact") return api.compactChat(request);
  if (command==="learn") {
    const {id,scope,prompt,thread,expected,choice}=request;
    return api.learn({id,scope,prompt:prompt.trimStart(),thread,expected,choice});
  }
  await api.sendChat(request);
  return true;
}

export class ChatOutboxes {
  private services=new WeakMap<WaitingQuestion["request"]["expected"],AbortSignal>();
  private entries=new Map<string,Entry>();
  private scheduled=new Set<Entry>();
  private stopped=false;

  constructor(private api:Delivery,private deliveryState:(address:ChatAddress)=>DeliveryState,
    private changed:(change:WorkspaceChange)=>void,private serviceSignal?:(host:string,name:string)=>AbortSignal|undefined) {}

  get pending() {
    return Array.from(this.entries.values()).some(({state})=>state.queue.items.length || state.proposal);
  }

  pendingThreads({id,scope}:ChatTarget) {
    const pending=new Set<string>();
    for (const {address,state} of this.entries.values()) {
      if (address.scope===scope && address.id===id && (state.queue.items.length || state.proposal)) pending.add(address.thread);
    }
    return pending;
  }

  shutdown() {
    this.stopped=true;
    this.entries.clear();
  }

  readonly requests:Handlers<OutboxRequests>={
    chatOutbox:address=>outboxView(this.entries.get(chatKey(address))?.state),
    outboxImage:address=>outboxImage(this.entries.get(chatKey(address))?.state.queue,address.item,address.group,address.index),
    changeOutbox:({id,scope,thread,command})=>{
      const address={id,scope,thread};
      const entry:Entry=this.entries.get(chatKey(address)) ?? {address,state:{queue:{items:[]}}};
      const {state}=entry;
      if (command.action==="draft") {
        state.queue.editing=waitingEdit(state.queue,command);
        return;
      }
      if (command.action==="finishProposal") this.write(entry,{...state,proposal:undefined});
      else if (command.action==="dismiss") this.write(entry,{...state,unchanged:undefined});
      else {
        const queue=updateQueue(address,state.queue,command,this.deliveryState(address));
        const question=command.action==="add" ? command.item : command.action==="reconfirm" ? queue.items[0] : undefined;
        const external=question?.request.external;
        if (question && external) {
          const signal=this.serviceSignal?.(external.host,external.service);
          if (signal?.aborted) throw new Error("接続が変更されました。送信先を確認してください。");
          if (signal) this.services.set(question.request.expected,signal);
        }
        this.write(entry,{...state,queue,unchanged:undefined});
      }
      this.schedule(entry);
    },
  };

  wake(change:WorkspaceChange) {
    if (!this.entries.size || !["conversation","tasks","agents","canvas","status","content"].includes(change.kind)) return;
    for (const entry of this.entries.values()) {
      const {id,scope}=entry.address;
      if (change.kind==="conversation" ? change.target.id===id && change.target.scope===scope :
          change.kind==="tasks" ? scope==="agent" && change.agent===id : "id" in change && change.id===id) this.schedule(entry);
    }
  }

  private write(entry:Entry,state:Outbox) {
    if (this.stopped) return;
    const {address}=entry;
    const key=chatKey(address);
    const activityChanged=!!(entry.state.queue.items.length || entry.state.proposal)!==!!(state.queue.items.length || state.proposal);
    entry.state=state;
    if (state.queue.items.length || state.proposal || state.unchanged) this.entries.set(key,entry);
    else this.entries.delete(key);
    this.changed({kind:"outbox",target:{id:address.id,scope:address.scope},thread:address.thread,activityChanged});
  }

  private schedule(entry:Entry) {
    const {queue,proposal}=entry.state;
    if (this.stopped || !queue.items.length || queue.sending || queue.paused || queue.editing || queue.error || proposal || this.scheduled.has(entry)) return;
    this.scheduled.add(entry);
    queueMicrotask(()=>{
      this.scheduled.delete(entry);
      if (this.entries.get(chatKey(entry.address))===entry) void this.drain(entry);
    });
  }

  private async drain(entry:Entry) {
    const {state,address}=entry;
    const {queue}=state;
    const head=queue.items[0];
    if (!head || queue.sending || queue.paused || queue.editing || queue.error || state.proposal) return;
    try {
      const data=this.deliveryState(address);
      const {selected}=data;
      const {blocked,paused}=queueStatus(queue,data);
      if (!selected || selected.id!==address.thread || selected.archived || selected.worker && workerActive(selected.worker) || data.review || blocked || paused) return;
      const attempt=queue.steerAttempt;
      if (data.atCapacity || data.running && (!attempt || attempt!==data.steerAttempt)) return;
      if (this.services.get(head.request.expected)?.aborted || head.request.expected.accountRevision!==data.accountRevision) throw new Error("接続が変更されました。送信先を確認してください。");
      this.write(entry,{queue:{...queue,sending:head.id,steerAttempt:undefined}});
      const result=await deliver(this.api,head,data.running ? attempt : undefined);
      const next={...entry.state.queue,sending:undefined};
      this.write(entry,{queue:result ? discard(next,head.id) : next,proposal:typeof result==="object" ? result : undefined,
        unchanged:result==="unchanged"});
      this.schedule(entry);
    } catch (reason) {
      if (this.services.get(head.request.expected)?.aborted) {
        // Reuse the per-question account confirmation after a service-only sign-in.
        head.request.expected={...head.request.expected,accountRevision:undefined};
      }
      if (reason instanceof ChatCapacityError) {
        this.write(entry,{queue:{...entry.state.queue,sending:undefined}});
        this.schedule(entry);
        return;
      }
      this.write(entry,{queue:{...entry.state.queue,sending:undefined,steerAttempt:undefined,error:String(reason)}});
    }
  }
}
