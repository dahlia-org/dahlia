import { BrowserView, BrowserWindow, Utils } from "electrobun/bun";
import type { ChatWindowAPI } from "../contract/api";
import type { Appearance } from "../contract/appearance";
import { storedAddress } from "../contract/chat-draft";
import type { ChatLocation, ChatServices, ChatWindowRequests, MainDestination } from "../contract/chat-window";
import type { Handlers } from "../contract/request";
import type { WorkspaceChange } from "../contract/workspace";
import type { Store } from "../storage/store";
import { ChatWindowIndex, type ChatWindowHandle } from "./chat-window-index";
import { revealWindow } from "./reveal-window";

type ChatWindowsStore = Pick<Store,"assistant"|"library"|"meetingTitle"|"preferences"|"workspace">;

type Services={
  store:ChatWindowsStore;appearance:()=>Appearance;services:()=>Handlers<ChatServices>;
  changed:(change:WorkspaceChange)=>void;showMain:(destination:MainDestination)=>void;
  openGatewaySettings:()=>Promise<boolean>;
};
type WindowHandle=ChatWindowHandle & {notify:(change:WorkspaceChange)=>void;canReload:()=>Promise<boolean>};

function chatServices(services:Handlers<ChatServices>):Handlers<ChatServices> {
  const {incomingRunPage,openRelated,stopThreadRun,delegationDetails,chatOperations,noticeWorkPage,chatDraft,changeChatDraft,chatDraftMarkers,chatOutbox,outboxImage,changeOutbox,mySkills,saveSkill,skillVersion,learn,previewReference,chatImage,
    sendChat,retryChat,chatProgress,interrupt,reviewTool,setChatApproval,delegationPage,delegationResult,stopDelegation,conversations,refreshChat,markChatRead,searchChats,updateThread,placeThreads,search,changeTask,moveWorker,resolveTask,models,gateways}=services;
  return {saveAgentModels:services.saveAgentModels,pluginCommands:services.pluginCommands,pluginText:services.pluginText,openAgentLink:services.openAgentLink,cancelGreeting:services.cancelGreeting,
    autoReviewConfig:services.autoReviewConfig,saveAutoReview:services.saveAutoReview,
    showCanvas:services.showCanvas,incomingRunPage,openRelated,stopThreadRun,delegationDetails,chatOperations,noticeWorkPage,chatDraft,changeChatDraft,chatDraftMarkers,chatOutbox,outboxImage,changeOutbox,mySkills,saveSkill,skillVersion,learn,previewReference,chatImage,
    sendChat,retryChat,chatProgress,interrupt,reviewTool,setChatApproval,delegationPage,delegationResult,stopDelegation,conversations,refreshChat,markChatRead,searchChats,updateThread,placeThreads,search,changeTask,moveWorker,resolveTask,models,gateways};
}

export function chatWindows({store,appearance,services,changed,showMain,openGatewaySettings}:Services) {
  const windows=new ChatWindowIndex<WindowHandle>(()=>changed({kind:"chatWindows"}),id=>store.assistant.turns.currentThread(id));
  let focused: {newChat:()=>void;canOpenMeeting:()=>Promise<boolean>} | undefined;
  const copyChatText:Handlers<ChatWindowRequests>["copyChatText"]=({text})=>Utils.clipboardWriteText(text);

  function entry(location:ChatLocation) {
    const {id,scope}=location;
    const agent=scope==="agent" ? store.assistant.agent(id) : undefined;
    const meeting=scope===undefined ? store.meetingTitle(id) : undefined;
    if (!scope && (meeting===undefined || store.library.metadata(id).trashed)) throw new Error("会議を復元してください。");
    return {location,workspace:store.workspace,agent,meeting,configured:!!store.preferences.read().model};
  }

  function openChatWindow(initial:ChatLocation) {
    store.assistant.requireChat(storedAddress(initial));
    if (windows.focus(initial)) return;
    const {id,scope}=initial;
    const {agent,meeting}=entry(initial);
    const rpc=BrowserView.defineRPC<ChatWindowAPI>({maxRequestTime:20_000,handlers:{requests:{
      ...chatServices(services()),appearance,copyChatText,windowChat:()=>entry(windows.location(handle)),
      selectWindowChat:({thread,position})=>{
        windows.location(handle);
        const next={id,scope,thread,position};
        store.assistant.requireChat(storedAddress(next));
        return windows.select(handle,next);
      },
      showMain:({view})=>showMain({location:windows.location(handle),view}),
      openGatewaySettings:()=>{
        windows.location(handle);
        return openGatewaySettings();
      },
    }}});
    const url="views://main/chat.html";
    const offset=(windows.list().length%7)*24;
    let title=agent?.name || meeting || "Dahlia";
    const view=new BrowserWindow({title,titleBarStyle:"hiddenInset",
      frame:{x:260+offset,y:130+offset,width:620,height:710},url,navigationRules:JSON.stringify(["^*",url]),rpc});
    const handle:WindowHandle={
      show:revealMatch=>{
        revealWindow(view);
        if (revealMatch) rpc.send.changed({kind:"chatWindows"});
      },close:()=>view.close(),
      prepareReclaim:key=>rpc.request.prepareReclaim({key}),cancelReclaim:()=>rpc.send.cancelReclaim({}),
      canReload:()=>rpc.request.canReload({}),notify:change=>{
        rpc.send.changed(change);
        if (change.kind==="agents" && scope==="agent" && change.id===id) {
          const name=store.assistant.agent(id).name;
          if (title!==name) {
            view.setTitle(name);
            title=name;
          }
        }
      },
    };
    windows.select(handle,initial);
    const commands={newChat:()=>rpc.send.newChat({}),canOpenMeeting:()=>rpc.request.canOpenMeeting({})};
    const clearFocus=()=>{if (focused===commands) focused=undefined;};
    view.on("focus",()=>{focused=commands;});
    view.on("blur",clearFocus);
    view.on("close",()=>{clearFocus();windows.closed(handle);});
  }

  const requests:Handlers<ChatWindowRequests>={
    mainChat:location=>{
      store.assistant.requireChat(storedAddress(location));
      return {...entry(location),detached:windows.has(location)};
    },
    chatWindows:()=>windows.list(),openChatWindow,copyChatText,reclaimChat:address=>windows.reclaim(address),
  };
  function notify(change:WorkspaceChange) {
    if (change.kind==="chatWindows" || change.kind==="recordingStatus" || change.kind==="recordings") return;
    for (const [handle,location] of windows.entries()) {
      if ("target" in change && (change.target.id!==location.id || change.target.scope!==location.scope)) continue;
      if (change.kind==="meeting" && (location.scope || change.id!==location.id)) continue;
      if (change.kind==="agents" && (location.scope!=="agent" || change.id && change.id!==location.id)) continue;
      if (change.kind==="meeting" && !location.scope && change.id===location.id &&
          (store.meetingTitle(change.id)===undefined || store.library.metadata(change.id).trashed)) {handle.close();continue;}
      if (change.kind==="conversation" && !location.thread && location.scope==="agent") windows.resolve(location);
      try {handle.notify(change);} catch {console.warn("Chat window update unavailable");}
    }
  }
  return {requests,notify,
    canOpenMeeting:async()=>{
      const source=focused;
      return !source || await source.canOpenMeeting() && source===focused;
    },
    newChatInFocusedWindow:()=>{
      if (!focused) return false;
      focused.newChat();
      return true;
    },
    hasAgent:(id:string)=>windows.list().some(location=>location.scope==="agent" && location.id===id),
    canReload:async ()=> (await Promise.all(Array.from(windows.entries(),([handle])=>handle.canReload()))).every(Boolean),
    close:()=>{for (const [handle] of windows.entries()) handle.close();},
  };
}
