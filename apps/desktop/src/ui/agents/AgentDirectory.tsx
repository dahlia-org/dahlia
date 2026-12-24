import { createContext, useContext, useEffect, useState, type ReactNode } from "react";
import type { Client } from "../../contract/api";
import type { Agent, AgentIdentity } from "../../contract/assistant";
import type { InboxCounts } from "../../contract/tasks";
import { requestError } from "../language";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { AgentDialog, type EditorTarget } from "./AgentDialog";

type Directory = {roster?:AgentIdentity[]; agents?:Agent[]};
type State = Directory & {showAgentSettings:(agent:string)=>void; counts:InboxCounts; error:string; retry:()=>void; edit:(target:EditorTarget)=>void};
type Props = Pick<State,"showAgentSettings"> & {api:Client; changes:EventTarget; mode:"hidden"|"sidebar"|"full"; children:ReactNode;
  created:(id:string)=>void; removed:(id:string)=>void};
const context=createContext<State | null>(null);

export function useAgentDirectory() {
  const directory=useContext(context);
  if (!directory) throw new Error("Missing AgentDirectory");
  return directory;
}

export function AgentDirectory({api,changes,mode,children,showAgentSettings,created,removed}:Props) {
  const [editor,edit]=useState<EditorTarget>();
  const [directory,update]=useState<Directory>({});
  const [counts,setCounts]=useState<InboxCounts>({total:0,byAgent:{}});
  const [listError,failList]=useState("");
  const [countError,failCount]=useState("");
  const [revision,refresh]=useState(0);
  useEffect(()=>{
    if (mode==="hidden") {
      update({});
      setCounts({total:0,byAgent:{}});
      failList("");
      failCount("");
      return;
    }
    if (mode==="sidebar") update(({roster})=>({roster}));
    const list=latestRequest();
    const unread=latestRequest();
    const reload=()=>list.run(async ():Promise<Directory>=>{
      if (mode==="sidebar") return {roster:await api.agentRoster({})};
      const agents=await api.agents({});
      return {agents,roster:agents.map(({id,name,avatar,color})=>({id,name,avatar,color}))};
    },value=>{update(value);failList("");},reason=>failList(requestError(reason)));
    const count=()=>unread.run(()=>api.inboxCounts({}),value=>{setCounts(value);failCount("");},reason=>failCount(requestError(reason)));
    const unsubscribe=observeWorkspace(changes,change=>{
      if (change.kind==="agents") void reload();
      if (change.kind==="tasks" || change.kind==="agents") void count();
    });
    void reload();
    void count();
    return ()=>{unsubscribe();list.cancel();unread.cancel();};
  },[api,changes,mode,revision]);
  return <context.Provider value={{...directory,counts,showAgentSettings,edit,error:listError || countError,retry:()=>refresh(value=>value+1)}}>
    {children}
    {editor && <AgentDialog target={editor} api={api} changes={changes} close={()=>edit(undefined)} created={created} removed={removed}/>}
  </context.Provider>;
}
