import { useState } from "react";
import { ArchiveRestore, ArrowLeft, Check, CheckCheck, ChevronDown, CornerUpLeft, History, Maximize2, PanelLeftOpen, Pencil, SquareArrowOutUpRight, SquarePen, X } from "lucide-react";
import type { Thread } from "../contract/assistant";
import { useNewChatTarget } from "./chat/NewChatCommands";
import type { ChatClient } from "../contract/chat-window";
import { useThreadShelf, type ThreadShelf } from "./chat/thread-shelf";
import { ThreadPicker } from "./chat/ThreadPicker";
import { hasUnread } from "./chat/thread-selection";
import { translate } from "./language";

type Props = ThreadShelf & {
  focusEmpty:()=>void;
  api:ChatClient; running:boolean; move:(row:Thread)=>Promise<boolean>;
  standalone?:boolean; moveWindow?:()=>void; windowLabel?:string; expand?:()=>void;
  update: (change: {thread: string; title?: string; archived?: boolean}) => Promise<boolean>;
};

export function ThreadBar({api,target,threads,agentThread,selected,disabled,running,open,update,move,error,standalone,moveWindow,windowLabel,drafts,expand,focusEmpty}: Props) {
  const [browsing,browse] = useState(false);
  const [title, setTitle] = useState<string>();
  const [saving, setSaving] = useState(false);
  const action = selected?.archived ? translate("復元") : selected?.settled ? translate("チャットに戻す") : translate("対応済みにする");
  const active = disabled || saving;
  const unread=threads.some(hasUnread);
  const destination=standalone ? translate("メインに戻す") : translate("別ウィンドウで開く");
  const hasHistory=threads.length>0 || drafts.items.length>0;
  const blocked=active || title!==undefined || browsing;
  useThreadShelf({target,threads,agentThread,selected,open,error,drafts,disabled:blocked});
  const agent=target.scope==="agent";
  const start=useNewChatTarget(open,blocked || agent,drafts.canCreate ? undefined : focusEmpty);
  async function save() {
    if (!selected || active) return;
    setSaving(true);
    try {
      const saved = title!==undefined ? await update({thread:selected.id,title}) : selected.archived
        ? await update({thread:selected.id,archived:false}) : await move(selected);
      if (saved) setTitle(undefined);
    } finally { setSaving(false); }
  }
  const direct=agent && (!selected || selected.id===agentThread);
  const personalMain=target.scope==="personal" && !standalone && !expand;
  if ((direct && !selected?.archived && !standalone) || personalMain) return null;
  if (title !== undefined) return <form className="thread-bar" data-unsaved onSubmit={event => { event.preventDefault(); void save(); }}>
    <input autoFocus aria-label={translate("会話名")} value={title} disabled={active} onChange={event => setTitle(event.target.value)}
      onKeyDown={event => { if (event.key === "Escape" && !event.nativeEvent.isComposing) setTitle(undefined); }}/>
    <button className="quiet" disabled={active || !title.trim()} aria-label={translate("保存")}><Check/></button>
    <button className="quiet" type="button" disabled={saving} aria-label={translate("キャンセル")} onClick={() => setTitle(undefined)}><X/></button>
  </form>;
  return <><div className="thread-bar">
    {windowLabel && <bdi className="chat-owner">{windowLabel}</bdi>}
    {expand && (selected && !selected.archived
      ? <button className="quiet dock-thread-title" disabled={active || running} aria-description={translate("会話名を変更")} onClick={() => setTitle(selected.title)}><bdi>{selected.title || translate("新しい会話")}</bdi></button>
      : <span className="dock-thread-title"><bdi>{selected?.title || translate("新しい会話")}</bdi></span>)}
    {agent && <span className="thread-title"><bdi>{selected?.title || translate("新しい会話")}</bdi></span>}
    {agent && !direct && <button className="quiet" disabled={active} onClick={()=>open(agentThread ?? "")}><ArrowLeft/>{translate("Bot のチャットに戻る")}</button>}
    {!expand && !agent && <button className="quiet history-trigger" aria-label={translate("会話履歴")} aria-description={unread ? translate("未読") : undefined} aria-haspopup="dialog" aria-expanded={browsing} disabled={active || !hasHistory} onClick={()=>browse(true)}>
      {selected?.settled && !selected.archived ? <CheckCheck aria-label={translate("対応済み")}/> : <History/>}
      <bdi>{selected?.title || translate("新しい会話")}</bdi>
      {unread && <i className="reply-dot" aria-hidden/>}{hasHistory && <ChevronDown/>}
    </button>}
    {selected && (!agent || selected.archived) && <>
      {!agent && !expand && <button className="quiet" disabled={active || running} aria-label={translate("会話名を変更")} onClick={() => setTitle(selected.title)}><Pencil/></button>}
      {/* The side panel header keeps only archive restore; settling stays in the sidebar list. */}
      {(!selected.worker || selected.archived) && (!expand || selected.archived) && <button className="quiet" disabled={active || !!selected.activity || selected.archived && running}
        aria-label={action} onClick={save}>{selected.archived ? <ArchiveRestore/> : selected.settled ? <CornerUpLeft/> : <CheckCheck/>}</button>}
    </>}
    {!agent && <button className="quiet" disabled={active || !drafts.canCreate} aria-label={translate("新しい会話")} aria-description={translate("新しい会話 (⇧⌘N)")} onClick={start}><SquarePen/></button>}
    {expand && <button className="quiet expand-chat" type="button" disabled={active} aria-label={translate("チャットをメインに表示")} onClick={expand}><Maximize2/></button>}
    {moveWindow && !expand && (!agent || standalone) && <button className="quiet move-chat" type="button" disabled={active && !standalone} aria-label={destination} onClick={moveWindow}>
      {standalone ? <PanelLeftOpen/> : <SquareArrowOutUpRight/>}</button>}
  </div>
    {browsing && !disabled && <ThreadPicker api={api} target={target} threads={threads} selected={selected} drafts={drafts} open={open} close={()=>browse(false)}/>}
  </>;
}
