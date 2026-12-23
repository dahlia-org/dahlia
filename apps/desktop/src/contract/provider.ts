import type { IntakeConnection, ServiceSelection } from "./gateway";

export const thinkingLevels = ["off","minimal","low","medium","high","xhigh","max"] as const;
export type Thinking = typeof thinkingLevels[number];
export type ModelChoice = {provider:string; model:string; thinking?:Thinking};
export type Model = {provider: string; model: string; name?:string; vision?:boolean; levels?:Thinking[]; defaultVisible?:boolean};
export class ModelFailure extends Error {}
export class ModelUnavailable extends ModelFailure {}
export type Delta = (text:string)=>void;
export type Steer = (input:{prompt:string; images?:string[]}, consumed:()=>void)=>Promise<boolean>;
export type RegisterSteering = (send:Steer)=>void;
export type ReviewSettings = {model?:ModelChoice; triageHost?:string};
export type ReviewAction = {tool:string; input:unknown} & ReviewSettings;
export type ReviewVerdict = {decision:"allow"}|{decision:"deny";reason:string}|{decision:"ask";cause:"unavailable"|"tooLarge"};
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
  tools?:ToolAccess; external?:ExternalAccess; beforeSend?:()=>void; registerReviewer?:RegisterReviewer;
};

export interface AssistantProvider {
  readonly accountRevision?: number;
  readonly connectionId?: string;
  complete(input: Completion, signal: AbortSignal, delta?: Delta, register?: RegisterSteering): Promise<string>;
}

export interface ProviderRuntime {
  readonly version: string;
  installed(): Promise<boolean>;
  install(): Promise<Model[]>;
  models(refresh?:boolean): Promise<Model[]>;
  credential(provider: string, key: string|null): Promise<void>;
}
