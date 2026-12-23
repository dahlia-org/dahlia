import { AppWindow, Check, FileText, FolderOpen, Pencil, Plus, RefreshCw, SquareArrowOutUpRight } from "lucide-react";
import type { Client } from "../../contract/api";
import { AgentDocument } from "../AgentDocument";
import { language, translate } from "../language";
import { ReviewList } from "./ReviewList";
import type { ViewActions } from "./useAgentViews";
import "./views.css";

type Props={views:ViewActions;path?:string};

function ViewList({views}:{views:ViewActions}) {
  const {catalog,selected,open,edit}=views;
  return <>
    {catalog?.views.map(view=>{
      const label=view.name[language()];
      return <div className="view-row" key={view.path} data-selected={selected===view}>
        <button className="view-select" aria-current={selected===view} aria-description={view.command ? translate("{0} を起動・表示…",label) : view.path}
          onClick={()=>open(view)}>
          {view.command ? <AppWindow/> : <FileText/>}
          <span><b>{label}</b><small>{view.path}</small></span>
          {selected===view && <Check/>}
        </button>
        {!view.command && <ViewWindowButton path={view.path} label={label} views={views}/>}
        <button className="view-action" aria-label={translate("{0} を編集",label)} aria-description={translate("ビューを編集")}
          onClick={()=>edit(view)}><Pencil/></button>
      </div>;
    })}
    {!catalog && !views.error && <p role="status">{translate("読み込み中…")}</p>}
    {views.error && <p role="alert">{translate("ビューの一覧を読み込めませんでした。")}</p>}
  </>;
}

function ViewWindowButton({path,label,views}:{path:string;label:string;views:ViewActions}) {
  return <button className="view-action" aria-label={translate("{0} を別ウィンドウで開く",label)}
    aria-description={translate("別ウィンドウで開く")} onClick={()=>views.openWindow(path)}><SquareArrowOutUpRight/></button>;
}

export function AgentViews({api,id,name,changes,path,views}:Props & {api:Client;id:string;name:string;changes:EventTarget}) {
  const {catalog,selected}=views;
  if (path) return <div className="agent-views">
    <AgentDocument key={path} api={api} id={id} path={path} actions={current=><>
      <ViewWindowButton path={current} label={current===path && selected ? selected.name[language()] : current} views={views}/>
      {current===path && selected && <button className="view-action" aria-label={translate("ビューを編集")}
        onClick={()=>views.edit(selected)}><Pencil/></button>}
    </>}/>
  </div>;
  return <div className="agent-views view-library">
    <div className="view-library-tools">
      <button onClick={views.reveal}><FolderOpen/>{translate("ホームを Finder で表示")}</button>
      <button aria-label={translate("再読込")} onClick={()=>void views.load()}><RefreshCw/></button>
    </div>
    {!!catalog?.conflicts?.length && <p role="alert">{catalog.conflicts.join("、")} {translate("の外部編集を残しました。対話にはアプリ内の設定を使用します。")}</p>}
    <ReviewList key={catalog?.revision} api={api} id={id} name={name} changes={changes}/>
    <div className="view-library-tools"><h2>{translate("登録済みのビュー")}</h2>
      <button disabled={!catalog} onClick={()=>views.edit()}><Plus/>{translate("ビューを追加")}</button>
    </div>
    {catalog && !catalog.views.length && <p>{translate("この Agent の文書やローカルアプリを登録すると、ここから開けます。")}</p>}
    <ViewList views={views}/>
  </div>;
}
