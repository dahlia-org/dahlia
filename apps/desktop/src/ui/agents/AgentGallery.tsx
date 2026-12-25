import { useEffect, useRef, useState } from "react";
import { ArrowRight, CalendarClock, FileText, FolderOpen, Link2, Plus, ShieldCheck, X } from "lucide-react";
import { workerMeetingTools } from "../../contract/agent-tools";
import { skills, templates } from "../../contract/agents";
import { translate, type Message } from "../language";
import { meetingAccessLabels } from "../meeting-access";
import { AgentAvatar } from "./AgentAvatar";
import type { Template } from "./agent-draft";
import { scheduleLabel, sharingScope } from "./schedule-options";
import "./agent-gallery.css";

const descriptions = {
  "Meeting Prep":"次の会議の議題と質問を用意",
  "Meeting Follow-up":"決定事項と次の行動をまとめて文案を作成",
  "Action Item Tracker":"会議をまたいで担当者と期限を追跡",
  "Account Analyst":"顧客別に商談の変化とリスクを分析",
  "Supervisor":"仕事をワーカーに任せて進捗を確認",
} as const satisfies Record<Template["name"],Message>;

type Props = {close:()=>void; loading:boolean; error:string; prepare:(url?:string)=>void; choose:(template?:Template)=>void};

export function AgentGallery({close,loading,error,prepare,choose}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [selected,select]=useState<Template>(templates[0]);
  const [url,setUrl]=useState("");
  useEffect(()=>{
    const element=dialog.current!;
    element.showModal();
    element.querySelector<HTMLInputElement>("input:checked")?.focus({preventScroll:true});
    return ()=>element.close();
  },[]);
  function cancel() {
    if (!loading) close();
  }
  return <dialog className="agent-gallery" aria-label="Dahlia Bots" aria-busy={loading} ref={dialog}
    onClick={event=>{if (event.target===event.currentTarget) cancel();}} onCancel={event=>{event.preventDefault();cancel();}}>
    <div className="gallery-content">
      <div className="gallery-heading">
        <h2>Dahlia Bots</h2>
        <button type="button" disabled={loading} onClick={()=>prepare()}><FolderOpen/>{loading ? translate("読み込み中…") : translate("パッケージを読み込む…")}</button>
        <button type="button" disabled={loading} onClick={()=>choose()}><Plus/>{translate("空の Bot")}</button>
        <button type="button" disabled={loading} aria-label={translate("閉じる")} onClick={cancel}><X/></button>
      </div>
      <form className="gallery-url" onSubmit={event=>{event.preventDefault(); if (url.trim()) prepare(url.trim());}}>
        <Link2 aria-hidden/>
        <input type="url" value={url} disabled={loading} placeholder="https://share.orca.dev/bots/share/…" aria-label={translate("Bot の URL")}
          aria-description={translate("Orca Bots の共有リンク、または .tar.gz・JSON の URL")} onChange={event=>setUrl(event.target.value)}/>
        <button type="submit" disabled={loading || !url.trim()}>{translate("URL から読み込む")}</button>
      </form>
      {error && <p role="alert">{error}</p>}
      <div className="gallery-columns">
        <div className="agent-templates" role="radiogroup" aria-label={translate("テンプレート")}>
          {templates.map(template=><label key={template.name}>
            <input type="radio" name="agent-template" value={template.name} checked={selected===template}
              disabled={loading} onChange={event=>{
                select(template);
                event.currentTarget.focus({preventScroll:true});
                event.currentTarget.closest("label")?.scrollIntoView({block:"nearest",inline:"nearest"});
              }}/>
            <AgentAvatar profile={template}/>
            <span><b>{template.name}</b><small>{translate(descriptions[template.name])}</small></span>
          </label>)}
        </div>
        <div className="gallery-preview">
          <TemplatePreview key={selected.name} template={selected}/>
          <div className="gallery-actions">
            <small>{translate("次の画面で名前と役割を編集できます。")}</small>
            <button type="button" disabled={loading} onClick={()=>choose(selected)}>{translate("テンプレートを使う")}<ArrowRight/></button>
          </div>
        </div>
      </div>
    </div>
  </dialog>;
}

function TemplatePreview({template}: {template:Template}) {
  return <section className="template-preview" tabIndex={0} aria-label={template.name}>
    <div className="template-intro">
      <AgentAvatar profile={template}/>
      <div><h3>{template.name}</h3><p>{translate(descriptions[template.name])}</p></div>
    </div>
    <ul className="template-skills" aria-label={translate("スキル")}>
      {template.skills.map(key=><li key={key}>{translate(skills[key].name)}</li>)}
    </ul>
    <h4><FileText/>SOUL.md</h4>
    <p>{translate(template.soul)}</p>
    <h4><CalendarClock/>{translate("予定の候補")}</h4>
    {template.schedules.length ? <>
      <small>{translate("予定は選んだものだけ追加され、自動実行は初期状態でオフです。")}</small>
      {template.schedules.map(item=><div className="template-trigger" key={item.trigger}>
        <b>{scheduleLabel(item)}</b><p>{translate(item.prompt)}</p><small>{sharingScope(item.trigger)}</small>
      </div>)}
    </> : <p>{translate("予定はありません。作成後に追加できます。")}</p>}
    <h4><ShieldCheck/>{translate("Bot のツール")}</h4>
    <small>{translate("チャットとタスクで利用できる範囲です。会議の共有には別途許可が必要です。")}</small>
    <ul className="template-access">{workerMeetingTools().map(name=><li key={name}>{translate(meetingAccessLabels[name])}</li>)}</ul>
  </section>;
}
