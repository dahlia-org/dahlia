import { Fragment, useState, type MouseEvent, type ReactNode } from "react";
import { Archive, CheckCheck, ChevronRight, CircleCheck, Clock3, CornerUpLeft, LoaderCircle, MessageCircle, Paperclip, SquarePen } from "lucide-react";
import type { ChatHit, Thread } from "../../contract/assistant";
import { useNewDraft } from "./NewChatCommands";
import { useThreadDisclosure } from "./useThreadDisclosure";
import { translate } from "../language";
import { ThreadTime } from "./RequestTime";
import { ChatLabel } from "./ChatResults";
import type { DraftDirectory, DraftRow } from "./draft-directory";
import { hasUnread, type ThreadGroup } from "./thread-selection";

const headings={chat:"チャット",settled:"対応済み",archived:"保管済み"} as const;
const icons={chat:MessageCircle,settled:CheckCheck,archived:Archive};
const activityIcons={pending:Clock3,running:LoaderCircle};
const pageSize=25;

type Props={
  agentThread?:string; group:ThreadGroup; rows:Thread[]; selected?:Thread; marked?:Set<string>; disabled:boolean;
  hits?:Map<string,ChatHit>; sidebar:boolean; supplemental:boolean; drafts?:DraftDirectory; clear:()=>void; openDraft:(thread:string)=>void;
  choose:(row:Thread,visible:Thread[],event:MouseEvent)=>void;
  branch?:(row:Thread)=>ReactNode;
  move:(row:Thread)=>void; menu:(row:Thread,event:MouseEvent)=>void;
};

function ThreadStatus({row}:{row:Thread}) {
  if (row.activity) return <small className="thread-active">{row.activity==="pending" ? translate("待機中") : translate("実行中")}</small>;
  if (hasUnread(row)) return <small className="thread-unread">{translate("未読")}</small>;
  const timestamp=row.lastReplyAt ?? row.updated;
  return timestamp===undefined ? null : <ThreadTime timestamp={timestamp}/>;
}

function DraftOption({row,current,disabled,open}:{row:DraftRow;current:boolean;disabled:boolean;open:(thread:string)=>void}) {
  const title=row.preview || (row.temporary ? translate("一時保存の下書き") : row.attached ? translate("添付した資料") : translate("新しい会話"));
  return <div className="thread-option" data-current={current}>
    <button className="quiet row" data-choice data-draft aria-current={current} aria-description={title} disabled={disabled} onClick={()=>open(row.thread)}>
      {row.attached ? <Paperclip aria-label={translate("添付あり")}/> : <SquarePen aria-hidden/>}
      <ChatLabel title={title}/><small className="thread-draft">{translate("未送信")}</small>
    </button>
  </div>;
}

export function ThreadSection({agentThread,group,rows,selected,marked,disabled,hits,sidebar,supplemental,drafts,clear,openDraft,choose,move,menu,branch}:Props) {
  const {button,expanded,toggle,onKeyDown}=useThreadDisclosure(group,sidebar,!!hits,clear);
  const [limit,more]=useState(pageSize);
  const start=useNewDraft(openDraft);
  const settled=group==="settled";
  const heading=supplemental ? translate("Bot の{0}",translate(headings[group])) : translate(headings[group]);
  const action=settled ? translate("チャットに戻す") : translate("対応済みにする");
  const unsent=drafts?.items ?? [];
  const showCount=!sidebar || group!=="chat" || !expanded;
  const visible=hits ? rows : rows.slice(0,Math.max(0,limit-unsent.length));
  const remaining=rows.length-visible.length+Math.max(0,unsent.length-limit);
  const hiddenUnread=rows.some((row,index)=>(!expanded || index>=visible.length) && hasUnread(row));
  if (!rows.length && !unsent.length && (supplemental || !sidebar || group==="archived")) return null;
  return <section className="thread-section" data-group={group} onKeyDown={onKeyDown}>
    <h3><button ref={button} className="quiet" aria-expanded={expanded} onClick={toggle}>
      {sidebar && heading}<ChevronRight aria-hidden/>{!sidebar && heading}{hiddenUnread && <i className="reply-dot" role="img" aria-label={translate("未読")}/>}
      {sidebar && !expanded && !!unsent.length && <small className="thread-draft" aria-description={translate("未送信の下書き：{0} 件",unsent.length)}>{translate("未送信")}</small>}
      {showCount && <span className="thread-count">{sidebar ? rows.length : rows.length+unsent.length}</span>}
    </button>
    {sidebar && drafts?.canCreate && <button className="quiet thread-create" disabled={disabled} aria-label={translate("新しい会話")}
      aria-description={drafts.buttonOnly ? undefined : translate("新しい会話 (⇧⌘N)")} onClick={start}><SquarePen/></button>}</h3>
    {expanded && unsent.slice(0,limit).map(row=><DraftOption key={row.thread} row={row} current={row.thread===drafts?.current}
      disabled={disabled} open={openDraft}/>)}
    {expanded && visible.map(row=>{
      const movable=!row.archived && row.id!==agentThread;
      const active=marked?.has(row.id) ?? false;
      const Icon=active ? CircleCheck : row.activity ? activityIcons[row.activity] : icons[group];
      const name=active && marked && marked.size>1 ? translate("{0} 件を{1}",marked.size,action) : action;
      return <Fragment key={row.id}><div className="thread-option" data-marked={active} data-current={row.id===selected?.id} data-unread={hasUnread(row) || undefined}
        onContextMenu={event=>{if (!disabled && movable) menu(row,event);}}>
        <button className="quiet row" data-choice aria-pressed={active} aria-current={row.id===selected?.id}
          aria-description={row.title} disabled={disabled} onClick={event=>choose(row,visible,event)}
          onKeyDown={event=>{
            if (event.metaKey && event.key==="Enter" && movable && !event.nativeEvent.isComposing) {
              event.preventDefault();move(row);
            }
          }}>
          <Icon aria-hidden data-activity={active ? undefined : row.activity}/>
          {row.activity && hasUnread(row) && <i className="reply-dot" role="img" aria-label={translate("未読")}/>}
          <ChatLabel title={row.title} hit={hits?.get(row.id)}/><ThreadStatus row={row}/>
        </button>
        {movable && <button className="quiet thread-place" aria-label={name} disabled={disabled || !!row.activity && !active}
          onClick={()=>move(row)}>{settled ? <CornerUpLeft/> : <CheckCheck/>}</button>}
      </div>{branch?.(row)}</Fragment>;
    })}
    {expanded && remaining>0 && <button data-choice className="quiet thread-more" onClick={()=>more(limit+pageSize)}>
      {translate("さらに {0} 件表示",Math.min(remaining,pageSize))}</button>}
  </section>;
}
