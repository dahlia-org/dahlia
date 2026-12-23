import { useEffect, useRef, useState } from "react";
import type { ChatClient, ChatWindowEntry, DetachedRequests } from "../../contract/chat-window";
import type { RequestClient } from "../../contract/request";
import { Chat } from "../Chat";
import { translate, useDisplayLanguage } from "../language";
import { observeWorkspace } from "../workspace-changes";
import { ServiceConnections } from "../useExternalService";
import { ChatPlacement } from "./window-placement";
import { NewChatCommands } from "./NewChatCommands";

type Props={api:ChatClient & RequestClient<DetachedRequests>;changes:EventTarget};

export function ChatWindow({api,changes}:Props) {
  useDisplayLanguage();
  const [entry,setEntry]=useState<ChatWindowEntry>();
  const [error,fail]=useState("");
  const revision=useRef(0);

  async function load() {
    const ticket=++revision.current;
    try {
      const current=await api.windowChat({});
      if (ticket===revision.current) {setEntry(current);fail("");}
    } catch (reason) {if (ticket===revision.current) fail(String(reason));}
  }
  useEffect(()=>{
    void load();
    return observeWorkspace(changes,event=>{
      if (event.kind==="preferences" || event.kind==="agents" || event.kind==="meeting" || event.kind==="chatWindows") void load();
    });
  },[api,changes]);

  function show(view:"chat"|"settings"|"inbox") {
    void api.showMain({view}).catch(reason=>fail(String(reason)));
  }
  async function select(thread:string,position?:number) {
    const ticket=++revision.current;
    try {
      const selected=await api.selectWindowChat({thread,position});
      if (ticket!==revision.current) return;
      if (selected) setEntry(previous=>previous && {...previous,location:{...previous.location,thread,position}});
      else void load();
    } catch (reason) {if (ticket===revision.current) fail(String(reason));}
  }
  const location=entry?.location;
  const label=entry?.agent?.name ?? (location?.scope ? translate("個人チャット") : entry?.meeting || translate("新しいミーティング"));
  return <NewChatCommands changes={changes}><div className="chat-window">
    <div className="chat-drag electrobun-webkit-app-region-drag"/>
    {error && <div className="error-banner" role="alert">{error}<button onClick={load}>{translate("再試行")}</button></div>}
    {entry && location ? <ChatPlacement.Provider value={{standalone:true,detached:()=>false,open:()=>show("chat"),reclaim:()=>show("chat")}}>
      <ServiceConnections.Provider value={{changes, manage:()=>api.openGatewaySettings({})}}>
        <Chat key={`${location.thread}:${location.position ?? ""}`} api={api} changes={changes} workspace={entry.workspace}
          id={location.id} scope={location.scope} agent={entry.agent} initialThread={location.thread} position={location.position}
          windowLabel={label} configureChat={entry.configured ? undefined : ()=>show("settings")}
          visitThread={select} resolveThread={thread=>{if (location.thread!==thread) void select(thread);}}
          visitInbox={entry.agent ? ()=>show("inbox") : undefined}/>
      </ServiceConnections.Provider>
    </ChatPlacement.Provider> : !error && <p className="empty" role="status">{translate("読み込み中…")}</p>}
  </div></NewChatCommands>;
}
