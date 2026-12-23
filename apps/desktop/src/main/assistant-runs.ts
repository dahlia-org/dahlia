import type { AgentTurn, ChatTarget, Generation } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import type { ChatAttempt } from "../storage/chat-attempts";
import type { LiveWork } from "../contract/chat-work";
import type { chatSteering } from "./chat-steering";
import type { ToolReviews } from "./tool-reviews";

type RunTarget = ChatTarget & Pick<Generation,"thread"|"operation">;
type Run = RunTarget & {
  runId:string; started:number; controller:AbortController;
  question?:ChatAttempt; partial?:{attempt:string;text:string;work?:LiveWork}; compacting?:boolean; waitingForModel?:boolean; createCanvas?:boolean;
  reviews?:ToolReviews; steering?:ReturnType<typeof chatSteering>; agentTurn?:AgentTurn; agentTurnModel?:ModelChoice;
};

const simultaneousChats = 3;

export class ChatCapacityError extends Error {
  constructor() { super("ほかの会話の回答を待ってから送信してください。"); }
}

function owns(target:ChatTarget,run:Run) {
  return target.id===run.id && target.scope===run.scope;
}

export class AssistantRuns {
  private active = new Map<string,Run>();

  get busy() { return this.active.size>0; }

  get occupiedThreads() {
    return [...this.active.values()].flatMap(run=>run.operation==="chat" && run.thread ? [run.thread] : []);
  }

  get reviewThreads() {
    return [...this.active.values()].flatMap(run=>run.operation==="chat" && run.thread && run.reviews?.needsDecision ? [run.thread] : []);
  }

  chats(target:ChatTarget) {
    return [...this.active.values()].filter(run=>run.operation==="chat" && owns(target,run));
  }

  chat(target:ChatTarget & {thread?:string}) {
    return this.chats(target).find(run=>run.thread===(target.thread ?? ""));
  }

  document(id:string) {
    return [...this.active.values()].find(run=>run.operation!=="chat" && run.id===id);
  }

  creatingCanvas(id:string) { return this.chats({id}).find(run=>run.createCanvas); }

  full(target:ChatTarget) { return this.chats(target).length>=simultaneousChats; }

  async execute<Result>(run:Run, work:()=>Promise<Result>, released:()=>void) {
    try {
      return await work();
    } finally {
      this.finish(run);
      released();
    }
  }

  async runCommand<Result>(target:ChatTarget & {thread?:string}, command:"compact"|"learn", changed:(thread?:string)=>void,
    execute:(signal:AbortSignal,onWaiting:(waiting:boolean)=>void)=>Promise<Result>) {
    const run = this.begin({...target,operation:"chat"});
    run.compacting = command === "compact";
    const notify = ()=>changed(run.thread);
    return this.execute(run,()=>{
      notify();
      return execute(run.controller.signal,this.waitingStatus(run,notify));
    },notify);
  }

  waitingStatus(run:Run,notify:()=>void) {
    return (waiting:boolean)=>{
      if (!this.active.has(run.runId) || run.waitingForModel===waiting) return;
      run.waitingForModel=waiting;
      notify();
    };
  }

  begin(target:RunTarget, {accept,controller=new AbortController(),createCanvas}:{accept?:()=>ChatAttempt;controller?:AbortController;createCanvas?:boolean}={}):Run {
    const {id,scope,operation}=target;
    if (operation==="chat" ? this.chat(target) : this.document(id)) throw new Error("生成が進行中です。");
    if (operation==="chat" && this.full(target)) throw new ChatCapacityError();
    const question=accept?.();
    const run:Run={id,scope,operation,question,controller,createCanvas,started:Date.now(),
      thread:operation==="chat" ? question?.thread ?? target.thread ?? "" : undefined,
      runId:question?.attempt ?? crypto.randomUUID()};
    this.active.set(run.runId,run);
    return run;
  }

  finish(run:Run) {
    this.active.delete(run.runId);
    run.controller.abort();
  }

  interrupt(target:ChatTarget & {runId:string;thread?:string}) {
    const run=this.active.get(target.runId);
    if (run && owns(target,run) && run.thread===target.thread) run.controller.abort();
  }

  abortAll(operation?:Generation["operation"]) {
    for (const run of this.active.values()) if (!operation || run.operation===operation) run.controller.abort();
  }
}
