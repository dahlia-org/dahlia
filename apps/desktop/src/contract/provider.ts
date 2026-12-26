import type { Harness } from "./pi-launch";
import type { IntakeConnection, ServiceSelection } from "./gateway";

export const thinkingLevels = ["off","minimal","low","medium","high","xhigh","max"] as const;
export type Thinking = typeof thinkingLevels[number];
export type ModelChoice = {provider:string; model:string; thinking?:Thinking};
export type Model = {provider: string; model: string; name?:string; workspace?:string; service?:string; vision?:boolean; levels?:Thinking[]; defaultVisible?:boolean};

// Cancel only this caller's wait. Other turns may share the catalog request.
export async function waitForModels(signal:AbortSignal,load:()=>Promise<Model[]>):Promise<Model[]> {
  signal.throwIfAborted();
  const cancelled=Promise.withResolvers<never>();
  const cancel=()=>cancelled.reject(signal.reason);
  signal.addEventListener("abort",cancel,{once:true});
  try { return await Promise.race([load(),cancelled.promise]); }
  finally { signal.removeEventListener("abort",cancel); }
}

export class RuntimeUnavailable extends Error {}
export class ModelFailure extends Error {}
export class ModelUnavailable extends ModelFailure {}
export type Delta = ((text:string)=>void) & {thinking?:(active:boolean,summary?:string)=>void};
export const thinkingPreviewLimit=4000;
export type Steer = (input:{prompt:string; images?:string[]}, consumed:()=>void)=>Promise<boolean>;
export type RegisterSteering = (send:Steer)=>void;
export type ReviewSettings = {model:ModelChoice; triageHost?:string};
export type ReviewAction = {tool:string; input:unknown} & ReviewSettings;
export type ReviewVerdict = {decision:"allow"}|{decision:"deny";reason:string}|{decision:"ask";cause:"unavailable"|"tooLarge"|"unconfigured"};
export type ActionReviewer = (action:ReviewAction)=>Promise<ReviewVerdict>;
export type RegisterReviewer = (reviewer:ActionReviewer)=>void;
export type ToolAccess = {
  definitions: {name:string;description:string;inputSchema:object}[];
  execute(name:string,args:unknown):string | Promise<string>;
};
export type ReadObservation = {input:unknown; result:unknown; failed:boolean};
export type ExternalAccess = ServiceSelection & {
  review:(name:string,args:unknown,denied?:(reason:string)=>void)=>Promise<boolean>;
  interactiveMcp?:true;
  page?:(action:string,args:unknown,signal:AbortSignal)=>Promise<boolean>;
  intake?:{
    registration:string; server:string;
    filterTools:(names:string[])=>string[];
    observe:(name:string,read:ReadObservation)=>void;
  };
};
export interface IntakeProvider extends AssistantProvider {
  intakeConnections():Promise<IntakeConnection[]>;
}
export type GenerationScheduling = {background?:boolean; onWaiting?:(waiting:boolean)=>void};
export interface GenerationScheduler {
  run<Result>(signal:AbortSignal, scheduling:GenerationScheduling, start:()=>Promise<Result>):Promise<Result>;
}
export type Completion = ModelChoice & GenerationScheduling & {
  system:string; prompt:string; cwd?:string; image?:string; images?:string[];
  tools?:ToolAccess; external?:ExternalAccess; beforeSend?:()=>void; onDispatch?:()=>void; registerReviewer?:RegisterReviewer;
};

export interface AssistantProvider {
  readonly accountRevision?: number;
  readonly harnessRevisions?: Readonly<Record<Harness,number>>;
  readonly connectionId?: string;
  complete(input: Completion, signal: AbortSignal, delta?: Delta, register?: RegisterSteering): Promise<string>;
}

export interface ProviderRuntime {
  readonly version: string;
  installed(): Promise<boolean>;
  readonly managed:boolean;
  activeVersion():Promise<string>;
  managedInstalled():Promise<boolean>;
  uninstall(revision:string):Promise<void>;
  models(refresh?:boolean,requiredProvider?:string,piOnly?:boolean,requiredModel?:string): Promise<Model[]>;
  credential(provider: string, key: string|null): Promise<void>;
}

export function harnessName({provider}:Pick<Model,"provider">) {
  return provider==="Codex" || provider==="Claude" ? provider : "Pi";
}

export function harnessRevision(runtime:AssistantProvider,harness:Harness) {
  return runtime.harnessRevisions?.[harness] ?? runtime.accountRevision;
}

// Only Pi has a durable identity that can be verified after a restart.
export function queuedConnection(runtime:AssistantProvider,session:string,...models:ModelChoice[]) {
  if (runtime.connectionId && models.every(model=>harnessName(model)==="Pi")) return runtime.connectionId;
  const revisions=models.map(model=>harnessRevision(runtime,harnessName(model)) ?? 0);
  return `${session}:${revisions.join(":")}`;
}

export type Turn={
  input:Completion; images:string[]; delta?:Delta; check():void;
  execute(name:string,args:unknown):Promise<string|undefined>;
};
