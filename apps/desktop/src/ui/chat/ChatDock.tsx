import { memo, useContext, useState } from "react";
import type { ChatClient } from "../../contract/chat-window";
import { Chat } from "../Chat";
import { translate } from "../language";
import { ChatPlacement } from "./window-placement";
import { SideDock } from "../dock/SideDock";
import type { WorkspaceDock } from "../dock/useWorkspaceDock";
import "./dock.css";

type Props={api:ChatClient;changes:EventTarget;workspace:string;configureChat?:()=>void;
  expand:(thread:string,position?:number)=>void};

const PersonalChat=memo(function PersonalChat({api,changes,workspace,configureChat,expand}:Props) {
  const [selection,select]=useState<{thread?:string;position?:number}>({});
  const placement=useContext(ChatPlacement);
  function visit(thread:string,position?:number) {
    const chat={id:"",scope:"personal" as const,thread,position};
    if (placement?.detached(chat)) return placement.open(chat);
    select({thread,position});
  }
  return <Chat key={JSON.stringify([selection.thread,selection.position])} api={api} changes={changes} workspace={workspace}
    id="" scope="personal" configureChat={configureChat} initialThread={selection.thread} position={selection.position}
    visitThread={visit} expand={expand}/>;
});

export function ChatDock({dock,...props}:Props & {dock:WorkspaceDock}) {
  return <SideDock dock={dock} label={translate("個人チャット")}><PersonalChat {...props}/></SideDock>;
}
