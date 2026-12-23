import { useEffect, useMemo, useState } from "react";
import type { AgentView, ViewCatalog } from "../../contract/agent-views";
import type { Client } from "../../contract/api";
import { requestError } from "../language";
import type { AgentPlace } from "../navigation";
import { latestRequest } from "../workspace-changes";

type Catalog=ViewCatalog & {conflicts?:string[]};
type Editing={id:string;revision:string;initial?:AgentView};
export type ViewActions=ReturnType<typeof useAgentViews>;

export function useAgentViews(api:Client,place:AgentPlace,visit:(place:AgentPlace)=>void) {
  const {agent:id,section}=place;
  const path=section==="view" ? place.path : undefined;
  const [result,update]=useState<{id:string;data?:Catalog;error?:string}>();
  const [editing,setEditing]=useState<Editing>();
  const [failure,fail]=useState("");
  const request=useMemo(latestRequest,[id,api]);
  const operation=useMemo(latestRequest,[id,api]);
  const catalog=result?.id===id ? result?.data : undefined;
  const selected=catalog?.views.find(view=>view.path===path && !view.command);
  const error=result?.id===id ? result?.error : undefined;
  function load() {
    if (!id) return;
    return request.run<Catalog>(()=>section==="views" ? api.agentHome({id}) : api.agentViewCatalog({id}),
      data=>update({id,data}),reason=>update({id,error:requestError(reason)}));
  }
  useEffect(()=>{
    fail("");
    if (section==="views" || section==="view") void load();
    return ()=>{request.cancel();operation.cancel();};
  },[request,operation,section,path]);
  useEffect(()=>setEditing(undefined),[id]);

  function edit(initial?:AgentView) {
    if (id && catalog) setEditing({id,revision:catalog.revision,initial});
  }
  async function save(view?:AgentView) {
    if (!editing || !id || editing.id!==id) return;
    const previous=editing.initial?.path;
    await api.registerView({id,revision:editing.revision,previous,view});
    setEditing(undefined);
    request.cancel();
    update(undefined);
    if (view && !view.command && view.path!==path) visit({page:"ai",agent:id,section:"view",path:view.path});
    else if (path && previous===path && (!view || view.command)) visit({page:"ai",agent:id,section:"views"});
    else void load();
  }
  function perform(action:()=>Promise<unknown>) {
    fail("");
    return operation.run(action,()=>{},reason=>fail(requestError(reason)));
  }
  function openWindow(path:string) {
    if (id) void perform(()=>api.showAgentView({id,path}));
  }
  function open(view:AgentView) {
    if (!id) return;
    const {path}=view;
    if (!view.command) return visit({page:"ai",agent:id,section:"view",path});
    if (catalog) void perform(()=>api.launchAgentView({id,path,revision:catalog.revision}));
  }
  return {catalog,selected,error,failure,dismiss:()=>fail(""),load,edit,open,openWindow,save,editing:editing?.id===id ? editing : undefined,
    copyChatLink:id ? ()=>api.copyAgentLink({id}) : undefined,
    close:()=>setEditing(undefined),reveal:()=>id && void perform(()=>api.revealAgent({id}))};
}
