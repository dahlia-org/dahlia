import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { render } from "@solidjs/web";
import { ChevronDown, FileText, History, Image, ImageOff, Info, TriangleAlert } from "@lucide/solid";
import { Popover } from "../../../lib/components/ui/popover";
import { ChatMarkdown } from "../../../lib/screens/ChatMarkdown";
import type { Client } from "../../contract/api";
import type { DocumentPage, SummarySource } from "../../contract/library";
import type { MeetingSnapshot } from "../../contract/workspace";
import type { Shot } from "../../contract/media";
import { summaryStyles } from "../../contract/ai-preferences";
import { summaryImageId } from "../../contract/summary-image-link";
import { createShotPreview } from "../images/shot-preview";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { intensity, modelName } from "../reasoning";
import { date } from "../time";
import { renderMermaid } from "./mermaid";
import { Confirm } from "../ConfirmButton";
import { summaryDraftBody } from "./summary-draft";
import { GenerateSummary } from "./GenerateSummary";
import { SummaryOutput } from "./SummaryOutput";

type API=Parameters<typeof GenerateSummary>[0]["api"] & Pick<Client,"document"|"saveDocument"|"image"> & Parameters<typeof SummaryOutput>[0]["api"];
type Props=Pick<Parameters<typeof GenerateSummary>[0],"generation"|"flush"> & {api:API;id:string;detail:MeetingSnapshot;draft:boolean;chat:(thread:string)=>void;visit:(shot:string)=>void;changes:EventTarget;notify:(message:string)=>void};

export function Summary(props:Props) {
  const t=createTranslator();
  const {api,id}=untrack(()=>({api:props.api,id:props.id}));
  const [page,display]=createSignal<DocumentPage>();
  const [revision,choose]=createSignal("");
  const [error,fail]=createSignal("");
  const [retry,reload]=createSignal(0);
  const [saving,lock]=createSignal(false);
  const current=createMemo(()=>props.draft ? null : props.detail.documents?.summary);
  const trashed=()=>!!props.detail.metadata?.trashed;
  const visible=createMemo(()=>new Map(props.detail.shots.filter(shot=>!shot.hidden && !trashed()).map(shot=>[shot.id,shot])));
  let content!:HTMLDivElement,working=false;
  createEffect(()=>[current(),revision(),retry()] as const,([head,revision])=>{
    fail("");display(undefined);
    if (head===null) {display({current:null,history:[],body:""});return;}
    let active=true;
    void api.document({id,kind:"summary",revision:revision || undefined}).then(result=>{
      if (!active) return;
      if (revision && revision===result.currentVersion) choose("");
      else display(result);
    },reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;};
  });
  async function adopt() {
    const selected=page();
    if (working || !revision() || !selected?.current || props.detail.generating || trashed()) return;
    working=true;lock(true);fail("");
    try {
      await api.saveDocument({id,kind:"summary",base:selected.current,body:selected.body,restoreFrom:revision()});
      choose("");
    } catch (reason) {fail(requestError(reason));}
    finally {working=false;lock(false);}
  }
  function localImage(url:string,alt:string) {
    const key=summaryImageId(url);
    if (!key) return;
    const mount=document.createElement("span");
    onCleanup(render(()=><Show when={visible().get(key)} fallback={alt || t("画像を表示できません。")}>
      {shot=><Reference api={api} id={id} shot={shot()} visit={props.visit} alt={alt}/>}
    </Show>,mount));
    return mount;
  }
  return <section class="editor" data-kind="summary" data-unsaved={saving() || undefined}>
    <SummaryDraft api={api} id={id} notify={props.notify}/>
    <Show when={!props.draft && !trashed() && !revision()}>
      <GenerateSummary api={api} changes={props.changes} id={id} current={page()?.current} detail={props.detail} generation={props.generation} flush={props.flush}/>
    </Show>
    <Show when={error()}><p role="alert">{error()} <button onClick={()=>reload(n=>n+1)}>{t("再試行")}</button>
      <Show when={revision() && !page()}><button onClick={()=>choose("")}>{t("現在の版に戻る")}</button></Show>
    </p></Show>
    <Show when={page()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{data=>{
      const markdown=()=>data().imageMarkdown ?? data().body;
      const entries=createMemo(()=>data().history.map(({id,created,origin},index)=>{
        const active=id===data().currentVersion;
        return {value:active ? "" : id,label:t(active ? "第{0}版 · 現在" : "第{0}版",data().history.length-index),
          details:date(created)+" · "+(origin==="編集" || origin==="復元" ? t(origin) : origin)};
      }));
      const selected=()=>entries().find(entry=>entry.value===revision());
      const references=()=>data().summaryImageIds ?? [];
      return <Show when={data().current} fallback={<div class="empty"><FileText/>{t("まだ要約がありません")}</div>}>
        <div class="summary-tools">
          <label class="summary-history" aria-description={selected()?.details}>
            <History/>{selected()?.label}<ChevronDown/>
            <select aria-label={t("{0}の履歴",t("要約"))} disabled={saving()} onChange={event=>choose(event.currentTarget.value)}>
              <For each={entries()}>{entry=><option value={entry.value} selected={revision()===entry.value}>{entry.label} · {entry.details}</option>}</For>
            </select>
          </label>
          <Show when={data().source} fallback={<span class="summary-unknown">{t("生成情報不明")}</span>}>
            {source=><Origin source={source()} recordings={props.detail.recordings}/>}
          </Show>
          <SummaryOutput api={api} changes={props.changes} notify={props.notify} id={id} page={data()} revision={revision()}
            drive={props.detail.summaryDrives?.[revision() || data().currentVersion || ""]} configured={!!props.generation?.chatConfigured} chat={props.chat}
            markdown={markdown()} content={()=>content} disabled={saving() || !!props.detail.generating}
            hasContent={data().summaryOnlyImages?.some(key=>visible().has(key)) ?? true} trashed={trashed()}/>
          <Show when={revision()}>
            <button disabled={saving()} onClick={()=>choose("")}>{t("現在の版に戻る")}</button>
            <Show when={!trashed()}><button class="adopt" disabled={saving() || !!props.detail.generating} onClick={adopt}>
              {t("この版を現在の版にする")}</button></Show>
          </Show>
        </div>
        <Show when={references().some(key=>visible().has(key))}>
          <section class="summary-references" aria-label={t("参照画像")}><h3>{t("参照画像")}</h3><div>
            <For each={references()}>{(key,index)=><Show when={visible().get(key)}>
              {shot=><Reference api={api} id={id} shot={shot()} visit={props.visit} number={index()+1} alt=""/>}
            </Show>}</For>
          </div></section>
        </Show>
        <div class="summary" ref={content}><ChatMarkdown content={markdown()} localImage={localImage} renderCodeBlock={({code,language,children})=>
          language?.toLowerCase()==="mermaid" ? <Diagram code={code} fallback={children}/> : children}/></div>
      </Show>;
    }}</Show>
  </section>;
}

function SummaryDraft(props:Pick<Props,"api"|"id"|"notify">) {
  const t=createTranslator();
  const key="document:"+untrack(()=>props.id)+":summary";
  const [draft,show]=createSignal<{raw:string;body:string}>();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  createEffect(()=>true,()=>{
    try {
      const raw=localStorage.getItem(key);
      if (raw!==null) show({raw,body:summaryDraftBody(raw)});
    } catch (reason) {fail(requestError(reason));}
  });
  async function copy() {
    lock(true);fail("");
    try {await props.api.copySummary({markdown:draft()!.body});props.notify(t("コピーしました"));}
    catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  function discard() {
    try {
      if (localStorage.getItem(key)!==draft()!.raw) {
        fail(t("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。"));return;
      }
      localStorage.removeItem(key);show(undefined);fail("");
    } catch (reason) {fail(requestError(reason));}
  }
  return <>
    <Show when={draft()}>{entry=><details class="summary-draft">
      <summary>{t("未保存の編集")}</summary>
      <p>{t("以前の要約の下書きです。内容をコピーしてから破棄できます。")}</p>
      <textarea readonly aria-label={t("未保存の編集")} value={entry().body}/>
      <div class="actions">
        <button disabled={busy()} onClick={copy}>{t("Markdown をコピー")}</button>
        <Confirm label={t("下書きを破棄")} disabled={busy()} run={discard}
          message={t("この編集を完全に破棄しますか？ 元の会議は変更されません。この操作は取り消せません。")}/>
      </div>
    </details>}</Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
  </>;
}

function Reference(props:Pick<Props,"id"|"api"|"visit"> & {shot:Shot;number?:number;alt:string}) {
  const t=createTranslator();
  let button!:HTMLButtonElement;
  const label=()=>props.number ? t("画像 {0} を表示",props.number) : props.alt || t("参照画像");
  const {api,id,key}=untrack(()=>({api:props.api,id:props.id,key:props.shot.id}));
  const {image,failure}=createShotPreview(api,id,key,createMemo(()=>props.shot.version),()=>button);
  return <button ref={button} class={props.number ? undefined : "summary-image"} aria-label={label()}
    aria-description={failure() || props.shot.caption || label()} onClick={()=>props.visit(key)}>
    <Show when={image()} fallback={failure() ? <ImageOff/> : <Image/>}>{src=>
      <img src={src()} alt="" onLoad={()=>{if (!props.number) button.style.setProperty("--preview-height",button.getBoundingClientRect().height+"px");}}/>}
    </Show>
    <Show when={props.number}><span>{props.number}</span></Show>
  </button>;
}

function Diagram(props:{code:string;fallback:HTMLPreElement}) {
  const t=createTranslator();
  const [png,show]=createSignal<string|null>();
  createEffect(()=>props.code,code=>{
    const controller=new AbortController();
    void renderMermaid(code,controller.signal).catch(()=>null).then(data=>{if (!controller.signal.aborted) show(data);});
    return ()=>controller.abort();
  });
  return <Show when={png()} fallback={<>{png()===null && <small>{t("図を表示できないため、Mermaid のコードを表示しています。")}</small>}{props.fallback}</>}>
    {data=><img class="summary-diagram" alt={t("Mermaid の図")} src={"data:image/png;base64,"+data()}/>}
  </Show>;
}

function Origin(props:{source:SummarySource;recordings:MeetingSnapshot["recordings"]}) {
  const t=createTranslator();
  const changed=createMemo(()=>{
    const revisions=new Set(props.source.revisions);
    const latest=props.recordings.flatMap(({revisions})=>revisions[0] ? [revisions[0].id] : []);
    return latest.length!==revisions.size || latest.some(key=>!revisions.has(key));
  });
  const imageDescription=({total,described,failed,timedOut}:NonNullable<SummarySource["images"]>)=>{
    const skipped=total-described-failed-timedOut;
    return [described && t("説明を使用：{0} 枚",described),skipped && t("資料なし：{0} 枚",skipped),
      failed && t("解析失敗：{0} 枚",failed),timedOut && t("時間切れ：{0} 枚",timedOut)].filter(Boolean).join(" · ");
  };
  const missed=()=>props.source.images ? props.source.images.failed+props.source.images.timedOut : 0;
  return <>
    <Popover label={t("生成情報")} triggerClass="summary-model" class="summary-origin" trigger={<><span>{props.source.model}</span><Info/></>}>
      {()=><><h3>{t("生成情報")}</h3><dl>
        <dt>{t("要求モデル")}</dt><dd>{props.source.requested ? modelName(props.source.requested) : t("記録なし")}</dd>
        <dt>{t("実行モデル")}</dt><dd>{modelName(props.source)} {props.source.thinking && t(intensity[props.source.thinking])}</dd>
        <dt>{t("要約スタイル")}</dt><dd>{t(summaryStyles[props.source.detail])}</dd>
        <Show when={props.source.images}>{images=><><dt>{t("画像の解析")}</dt><dd>{imageDescription(images())}</dd></>}</Show>
      </dl></>}
    </Popover>
    <Show when={changed() || missed()>0}><div role="status" class="summary-warning"><TriangleAlert/>
      {changed() && <span>{t("現在の文字起こしと異なります")}</span>}
      {missed()>0 && <span>{t("{0} 枚を解析できませんでした",missed())}</span>}
    </div></Show>
  </>;
}
