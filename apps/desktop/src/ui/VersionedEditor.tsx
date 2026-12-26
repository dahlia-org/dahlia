import { requestError, translate } from "./language";
import { useEffect, useRef, useState } from "react";
import { LayoutTemplate, Sparkles } from "lucide-react";
import type { Client, State } from "../contract/api";
import type { Generation } from "../contract/assistant";
import type { DocumentPage } from "../contract/library";
import { exampleCanvas } from "../contract/canvas";
import { Canvas } from "./Canvas";
import { useChatCatalog } from "./chat/ChatModel";
import { destinationLabel, resolveDestination } from "./reasoning";
import { CanvasStart } from "./canvas/CanvasStart";
import { CanvasToolbar } from "./canvas/CanvasToolbar";

type Props = Pick<State,"generating" | "generation"> & {
  api: Client; changes:EventTarget;
  id: string;
  meetingTitle: string;
  current?: string | null;
  draft: boolean;
  trashed?:boolean;
  creatingCanvasThread?:string;
  live?:boolean;
  openChat: (thread: string) => void;
  openAISettings: () => void;
};

export function VersionedEditor({api,changes,id,meetingTitle,draft,trashed,generating,current,openChat,generation,openAISettings,creatingCanvasThread,live}: Props) {
  const [page,setPage] = useState<DocumentPage>();
  const [body,setBody] = useState("");
  const [revision,setRevision] = useState("");
  const [selection,select] = useState("");
  const [error,setError] = useState("");
  const [working,setBusy] = useState(false);
  const busy=working || selection!==revision;
  const [preview,setPreview] = useState(false);
  const [writing,setWriting] = useState(false);
  const [stale,setStale] = useState(false);
  const [prompt,setPrompt] = useState("");
  const preparing = useRef(false);
  const key = `document:${id}:canvas`;
  useEffect(() => {
    let cancelled = false;
    if (current===null && selection) { select(""); return; }
    const load:Promise<DocumentPage> = draft ? Promise.resolve({current:null,body:"",history:[]}) : api.document({id,kind:"canvas",revision:selection || undefined});
    load.then(result => {
      if (cancelled) return;
      if (selection && selection===result.currentVersion) { select(""); return; }
      const saved = !selection && localStorage.getItem(key);
      const edit = saved ? JSON.parse(saved) : undefined;
      if (page?.current && !result.current) {
        setWriting(false); setPreview(false); setError("");
      }
      if (!page || revision!==selection || !page.current && result.current && !edit) setPreview(!!result.current && !edit);
      setRevision(selection);
      setPage(result);
      setStale(!!edit && edit.base !== result.current && edit.body !== result.body);
      setBody(edit?.body ?? result.body);
    }).catch(reason => { if (!cancelled) { select(revision); setError(requestError(reason)); } });
    return () => { cancelled = true; };
  },[api,id,draft,selection,current]);

  function edit(value:string) {
    if (!page) return;
    setBody(value);
    if (draft && !preparing.current) {
      preparing.current = true;
      void api.organize({id}).catch(reason=>{ preparing.current=false; setError(String(reason)); });
    }
    try {
      if (value === page.body) localStorage.removeItem(key);
      else localStorage.setItem(key,JSON.stringify({base:page.current,body:value}));
    } catch { setError(translate("一時保存できません。画面を切り替える前に保存してください。")); }
  }

  async function save() {
    if (!page || busy || stale) return;
    setBusy(true);
    try {
      const result = await api.saveDocument({id,kind:"canvas",body,base:page.current,restoreFrom:revision || undefined});
      if (!revision) localStorage.removeItem(key);
      setPage(result);
      setRevision("");
      select("");
      setError("");
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  async function exportCanvas(copy:boolean) {
    if (!page?.current) return;
    setBusy(true); setError("");
    try { await api.exportCanvas({id,revision:page.current,copy}); }
    catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  const {catalog}=useChatCatalog(api,changes);
  const expected=generation.canvasDestination;
  const ready=expected && resolveDestination(expected,catalog);
  const label=expected && destinationLabel(expected,catalog);
  async function generate(request:Generation) {
    if (!ready || !page || working || generating || revision || stale || page.body!==body || page.current!==request.base) return;
    setBusy(true); setError("");
    try {
      await api.generate({...request,expected});
      const latest = await api.document({id,kind:"canvas"});
      setPage(latest);
      setBody(latest.body);
      setPrompt(""); setPreview(true);
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  const configured = !!expected;
  const drawing=!!(creatingCanvasThread || live || trashed);
  const generateActions = !revision && page && <fieldset className="actions generate" disabled={busy || !!generating || drawing}>
    <input aria-label={translate("生成の追加指示")} placeholder={translate("追加の指示（任意）")} value={prompt} onChange={event=>setPrompt(event.target.value)}/>
    {label && <small><bdi>{label}</bdi></small>}
    {configured ? <button disabled={!ready || stale || page.body!==body} onClick={()=>generate({id,operation:"canvas",prompt,base:page.current})}>
      <Sparkles/>{generating==="canvas" ? translate("生成中…") : translate("AI で生成")}</button>
      : <button onClick={openAISettings}><Sparkles/>{translate("AI を設定")}</button>}
  </fieldset>;
  const template = !revision && !body && !busy && !stale && !drawing &&
    <button onClick={()=>{edit(JSON.stringify(exampleCanvas,null,2)); setPreview(true);}}><LayoutTemplate/>{translate("図のひな形")}</button>;
  const empty = page && !page.current && !revision && !writing && !body && !stale;
  const dirty=!!page && body!==page.body;
  const quick=!revision && !dirty && !stale && !drawing && <details className="canvas-quick">
    <summary><Sparkles/>{translate("チャットを使わずに生成")}</summary>{generateActions}
  </details>;
  return <section className="editor" data-kind="canvas" aria-busy={busy} data-unsaved={busy || !!error || !!prompt || stale || dirty || undefined}>
    {error && <p role="alert">{error}</p>}
    {page && <CanvasToolbar api={api} id={id} page={page} revision={revision} available={!draft && !trashed}
      meetingTitle={meetingTitle} deleteLocked={!!(live || creatingCanvasThread || generating==="canvas")}
      busy={busy} stale={stale} dirty={dirty} empty={!!empty} preview={preview} select={select} toggle={()=>setPreview(!preview)}
      save={save} output={exportCanvas} report={setError}/>}
    {empty ? <CanvasStart key={id} api={api} id={id} expected={expected} label={label} ready={!!ready} disabled={busy || !!generating || drawing}
      draft={draft} trashed={trashed} live={!!live} thread={creatingCanvasThread} template={template} prompt={prompt} edit={setPrompt}
      openChat={openChat} configure={openAISettings} write={()=>setWriting(true)} quick={()=>generate({id,operation:"canvas",prompt,base:null})}/>
      : page && <>{template}
      {stale && <div className="actions">{translate("新しい版があります。")}<button onClick={()=>{ setStale(false); edit(body); }}>{translate("下書きを次の版として編集")}</button>
        <button onClick={()=>{ setStale(false); edit(page.body); }}>{translate("下書きを破棄")}</button></div>}
      {quick}
      {preview ? <Canvas api={api} source={body}/>
        : <textarea className="note" autoFocus={writing} aria-label="Canvas" placeholder={translate("{0}を入力…", "Canvas")} value={body} readOnly={busy || stale || !!revision} onChange={event=>edit(event.target.value)}/>}
    </>}
  </section>;
}
