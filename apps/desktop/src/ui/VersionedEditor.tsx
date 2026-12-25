import { requestError, translate } from "./language";
import { useEffect, useRef, useState } from "react";
import { FileText, LayoutTemplate, PenLine, Sparkles } from "lucide-react";
import type { Client, State } from "../contract/api";
import type { Generation } from "../contract/assistant";
import type { DocumentKey, DocumentPage } from "../contract/library";
import type { SummaryImageReview } from "../contract/summary-images";
import { exampleCanvas } from "../contract/canvas";
import { Canvas } from "./Canvas";
import { CanvasStart } from "./canvas/CanvasStart";
import { CanvasToolbar } from "./canvas/CanvasToolbar";
import type { SummaryStyle } from "../contract/ai-preferences";
import { SummaryStyleSelect } from "./GenerationOptions";
import { SummaryOutput } from "./summary/SummaryOutput";
import { SummaryImagePicker } from "./summary/SummaryImagePicker";
import { SummaryHistory } from "./summary/SummaryHistory";
import { SummaryOrigin } from "./summary/SummaryOrigin";
import { SummaryReferences } from "./summary/SummaryReferences";

type Props = DocumentKey & Pick<State,"generating" | "recordings" | "generation" | "shots"> & {
  api: Client;
  meetingTitle: string;
  current?: string | null;
  draft: boolean;
  trashed?:boolean;
  creatingCanvasThread?:string;
  live?:boolean;
  openChat: (thread: string) => void;
  visitShot: (shot:string) => void;
  openSummarySettings: () => void;
  openAISettings: () => void;
};

export function VersionedEditor({api,id,meetingTitle,kind,draft,trashed,generating,current,recordings,shots,visitShot,openChat,generation,openSummarySettings,openAISettings,creatingCanvasThread,live}: Props) {
  const [page,setPage] = useState<DocumentPage>();
  const [body,setBody] = useState("");
  const [revision,setRevision] = useState("");
  const [selection,select] = useState("");
  const [error,setError] = useState("");
  const [working,setBusy] = useState(false);
  const [review,setReview] = useState<{images:SummaryImageReview;request:Generation}>();
  const busy=working || !!review || selection!==revision;
  const [preview,setPreview] = useState(false);
  const [writing,setWriting] = useState(false);
  const [stale,setStale] = useState(false);
  const [prompt,setPrompt] = useState("");
  const [style, setStyle] = useState<SummaryStyle | "">("");
  const preparing = useRef(false);
  const key = `document:${id}:${kind}`;
  const title = kind === "summary" ? translate("要約") : "Canvas";
  useEffect(() => {
    let cancelled = false;
    if (kind==="canvas" && current===null && selection) { select(""); return; }
    const load:Promise<DocumentPage> = draft ? Promise.resolve({current:null,body:"",history:[]}) : api.document({id,kind,revision:selection || undefined});
    load.then(result => {
      if (cancelled) return;
      if (selection && selection===result.currentVersion) { select(""); return; }
      const saved = !selection && localStorage.getItem(key);
      const edit = saved ? JSON.parse(saved) : undefined;
      if (kind==="canvas" && page?.current && !result.current) {
        setWriting(false); setPreview(false); setError("");
      }
      if (!page || revision!==selection || kind==="canvas" && !page.current && result.current && !edit) setPreview(!!result.current && !edit);
      setRevision(selection);
      setPage(result);
      setStale(!!edit && edit.base !== result.current && edit.body !== result.body);
      setBody(edit?.body ?? result.body);
    }).catch(reason => { if (!cancelled) { select(revision); setError(requestError(reason)); } });
    return () => { cancelled = true; };
  },[api,id,kind,draft,selection,current]);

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
    if (!page || busy || stale || (revision && kind==="summary" && generating)) return;
    setBusy(true);
    try {
      const result = await api.saveDocument({id,kind,body,base:page.current,restoreFrom:revision || undefined});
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
  async function generate(request:Generation) {
    if (!page || working || generating || revision || stale || page.body!==body || page.current!==request.base) return;
    setReview(undefined);
    setBusy(true); setError("");
    try {
      if (request.operation==="summary" && !request.imageSelection) {
        const images=await api.reviewSummaryImages({id});
        if (images.candidates.length) {
          setReview({images,request});
          return;
        }
        request={...request,imageSelection:{revision:images.revision,included:[]}};
      }
      await api.generate(request);
      const latest = await api.document({id,kind});
      setPage(latest);
      setBody(latest.body);
      setPrompt(""); setPreview(true);
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }
  const configured = kind === "summary" ? generation.summaryConfigured : generation.chatConfigured;
  const drawing=kind==="canvas" && !!(creatingCanvasThread || live || trashed);
  const generateActions = !revision && page && <fieldset className="actions generate" disabled={busy || !!generating || drawing}>
    <input aria-label={translate("生成の追加指示")} placeholder={translate("追加の指示（任意）")} value={prompt} onChange={event=>setPrompt(event.target.value)}/>
    {kind === "summary" && <SummaryStyleSelect value={style} change={setStyle} defaultStyle={generation.summaryStyle}/>}
    {configured ? <button disabled={stale || page.body!==body} onClick={()=>generate({id,operation:kind,prompt,base:page.current,
      detail:kind==="summary" ? style || generation.summaryStyle : undefined})}><Sparkles/>{generating===kind ? translate("生成中…") : translate("AI で生成")}</button>
      : <button onClick={kind==="summary" ? openSummarySettings : openAISettings}><Sparkles/>{translate("AI を設定")}</button>}
  </fieldset>;
  const template = kind==="canvas" && !revision && !body && !busy && !stale && !drawing &&
    <button onClick={()=>{edit(JSON.stringify(exampleCanvas,null,2)); setPreview(true);}}><LayoutTemplate/>{translate("図のひな形")}</button>;
  const empty = page && !page.current && !revision && !writing && !body && !stale;
  const dirty=!!page && body!==page.body;
  const quick=kind==="canvas" && !revision && !dirty && !stale && !drawing && <details className="canvas-quick">
    <summary><Sparkles/>{translate("チャットを使わずに生成")}</summary>{generateActions}
  </details>;
  const savedSummary=kind==="summary" && page?.current && !stale && !dirty && body.trim()
    ? {id,current:page.current,revision:revision || undefined} : undefined;
  const togglePreview=<button onClick={()=>setPreview(!preview)}>{preview ? translate("本文") : translate("プレビュー")}</button>;
  return <section className="editor" data-kind={kind} aria-busy={busy} data-unsaved={busy || !!error || !!prompt || stale || dirty || undefined}>
    {review && <SummaryImagePicker api={api} id={id} review={review.images} busy={working || !!generating}
      stale={stale || !page || page.current!==review.request.base || page.body!==body} cancel={()=>setReview(undefined)}
      confirm={imageSelection=>generate({...review.request,imageSelection})}/>}
    {error && <p role="alert">{error}</p>}
    {kind==="canvas" && page && <CanvasToolbar api={api} id={id} page={page} revision={revision} available={!draft && !trashed}
      meetingTitle={meetingTitle} deleteLocked={!!(live || creatingCanvasThread || generating==="canvas")}
      busy={busy} stale={stale} dirty={dirty} empty={!!empty} preview={preview} select={select} toggle={()=>setPreview(!preview)}
      save={save} output={exportCanvas} report={setError}/>}
    {empty && kind==="canvas" ? <CanvasStart key={id} api={api} id={id} configured={configured} disabled={busy || !!generating || drawing}
      draft={draft} trashed={trashed} live={!!live} thread={creatingCanvasThread} template={template} prompt={prompt} edit={setPrompt}
      openChat={openChat} configure={openAISettings} write={()=>setWriting(true)} quick={()=>generate({id,operation:"canvas",prompt,base:null})}/> : empty ? <div className="empty document-start">
      <FileText/><b>{translate("{0}を作成", title)}</b>
      <p>{configured ? translate("会議の内容を設定したモデルに送って生成するか、自分で書き始められます。")
        : translate("AI で生成するにはモデルを選びます。自分で書く場合は設定不要です。")}</p>
      {generateActions}
      <div className="actions"><button disabled={busy} onClick={()=>setWriting(true)}><PenLine/>{translate("自分で書く")}</button></div>
    </div> : page && <>{kind==="summary" ? <div className="summary-tools">
      {page.current && <>
        <SummaryHistory page={page} revision={revision} choose={select} disabled={busy || dirty || stale}/>
        <SummaryOrigin key={revision || page.current} source={page.source} recordings={recordings}/>
      </>}
      <div className="summary-edits">
        {revision ? <>
          <span>{translate("閲覧専用")}</span>
          <button disabled={busy} onClick={()=>select("")}>{translate("現在の版に戻る")}</button>
          <button className="adopt" disabled={busy || !!generating} onClick={save}>{translate("この版を現在の版にする")}</button>
        </> : <>
          {dirty && <span>{translate("未保存")}</span>}
          {togglePreview}
          <button className="save" disabled={busy || stale || !dirty} onClick={save}>{translate("保存")}</button>
        </>}
      </div>
    </div> : template}
      {stale && <div className="actions">{translate("新しい版があります。")}<button onClick={()=>{ setStale(false); edit(body); }}>{translate("下書きを次の版として編集")}</button>
        <button onClick={()=>{ setStale(false); edit(page.body); }}>{translate("下書きを破棄")}</button></div>}
      {kind==="summary" ? generateActions : quick}
      {kind==="summary" && page.summaryImageIds && !revision && (!preview || dirty) && <p className="summary-edit-hint">
        {translate("本文を変更すると Markdown の新版になります。元の構造と画像の参照は履歴に残ります。")}
      </p>}
      {preview && savedSummary && !!page.summaryImageIds?.length && <SummaryReferences api={api} id={id} shots={shots}
        references={page.summaryImageIds} visit={visitShot} disabled={busy || !!trashed}/>}
      {kind==="summary" && <SummaryOutput key={`${id}:${savedSummary?.current}:${revision}`} api={api} body={body}
        preview={preview} target={savedSummary} disabled={busy || !!generating} openChat={openChat}
        configureChat={generation.chatConfigured ? undefined : openAISettings}/>}
      {preview && kind==="summary" ? null : preview ? <Canvas api={api} source={body}/>
        : <textarea className="note" autoFocus={writing} aria-label={title} placeholder={translate("{0}を入力…", title)} value={body} readOnly={busy || stale || !!revision} onChange={event=>edit(event.target.value)}/>}
    </>}
  </section>;
}
