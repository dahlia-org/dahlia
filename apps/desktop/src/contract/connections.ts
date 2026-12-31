import type { Harness } from "./pi-launch";
import type { Request } from "./request";

export const destinations=["Pi"] as const;
export const mcpSources=["Codex","Claude"] as const;
export type Source=typeof mcpSources[number];
export type Candidate={
  source:Source;name:string;endpoint:string;digest:string;identity:string;disabled:boolean;
  type:"stdio"|"http";ignored:string[];
};
export type McpDraft={name:string} & (
  | {type:"stdio";command:string;args:string[];env:[string,string][];inherit:string[]}
  | {type:"http";url:string;headers:[string,string][];envHeaders:[string,string][];bearer:string}
);
export type Connection={id:string;name:string;enabled:Harness[]} & (
  | {source:"Unity";host:string}
  | {source:"Dahlia";intakeService:string;restrictDiscovery:boolean;copiedFrom?:Source;type:McpDraft["type"];endpoint:string;sourceName?:string}
);
export type UnityModel={host:string;service:string;harness:Harness;id:string;vision?:boolean};
export type Connections={automationScope?:true;accounts:string[];serviceRevisions?:Record<string,string>;workspaceNames?:Record<string,string>;servers:Connection[];models:UnityModel[]};
export type ConnectionAction=
  | {action:"read"|"cancel"}
  | {action:"login";host:string;workspaceName?:string;service?:string}
  | {action:"rename";host:string;workspaceName:string}
  | {action:"syncModels";host:string}
  | {action:"logout";host:string}
  | {action:"add";host:string;service:string}
  | {action:"model";host:string;service:string;harness:"Pi"}
  | {action:"removeModel";id:string}
  | {action:"import";source:Source;digest:string;draft?:McpDraft}
  | {action:"create";draft:McpDraft}
  | {action:"edit";id:string;draft:McpDraft}
  | {action:"remove";id:string}
  | {action:"enable";id:string;harness:"Pi";enabled:boolean}
  | {action:"link";enabled:boolean};
export type ConnectionRequests={
  connections:Request<ConnectionAction,Connections & {linked:boolean;link:string;unavailable:Record<string,Harness[]>}>;
  discoverMcp:Request<{host:string},string[]>;
  importDraft:Request<{source:Source;digest:string}|{id:string},McpDraft>;
  importCandidates:Request<{source:Source},Candidate[]>;
};
