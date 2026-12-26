import type { Harness } from "./pi-launch";
import type { Request } from "./request";

export const destinations=["Pi"] as const;
export type Source="Codex"|"Claude";
export type Candidate={source:Source;name:string;endpoint:string;digest:string};
export type Connection={id:string;name:string;enabled:Harness[]} & (
  | {source:"Unity";host:string}
  | {source:Source;endpoint:string}
);
export type UnityModel={host:string;service:string;harness:Harness;id:string;vision?:boolean};
export type Connections={accounts:string[];workspaceNames?:Record<string,string>;toolAccounts:string[];servers:Connection[];models:UnityModel[]};
export type ConnectionAction=
  | {action:"read"|"cancel"}
  | {action:"login";host:string;workspaceName?:string;tools?:boolean;service?:string}
  | {action:"rename";host:string;workspaceName:string}
  | {action:"syncModels";host:string}
  | {action:"logout";host:string;tools?:boolean}
  | {action:"add";host:string;service:string}
  | {action:"model";host:string;service:string;harness:"Pi"}
  | {action:"removeModel";id:string}
  | {action:"import";source:Source;digest:string}
  | {action:"remove";id:string}
  | {action:"enable";id:string;harness:"Pi";enabled:boolean}
  | {action:"link";enabled:boolean};
export type AccountRequests={
  prepareAccount:Request<{}>;
  cancelAccount:Request<{}>;
};
export type ConnectionRequests={
  connections:Request<ConnectionAction,Connections & {linked:boolean;link:string;unavailable:Record<string,Harness[]>}>;
  discoverMcp:Request<{host:string},string[]>;
  importCandidates:Request<{source:Source},Candidate[]>;
};
