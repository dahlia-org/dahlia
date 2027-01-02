import { createEffect, createSignal, For, Show, untrack } from "solid-js";
import { AudioLines, ChevronLeft, ChevronRight, Mic, Monitor, RefreshCw } from "@lucide/solid";
import type { Client } from "../contract/api";
import { linePageCharacters } from "../contract/media";
import type { LineHit, AudioInput, ConfirmedCursor, ConfirmedPage, LineCursor, LinePage, Recording, RecordingJob } from "../contract/media";
import { requestError } from "./language-core";
import { createLanguage, createTranslator } from "./language";
import { recordingPreview } from "./Recording";
import { speechFollow } from "./speech-follow";
import { date, elapsed, phases } from "./time";
import { failureMessage } from "./transcription";

type API=Pick<Client,"locateLine"|"lines"|"correctLine"|"captions"|"confirmedHead"|"confirmed"|"restoreTranscript"|"transcribe"|"speechCatalog"|"cancel">;
type Correction=Parameters<API["correctLine"]>[0];
type Props={api:API;initialRecording?:string;hit?:LineHit;id:string;recordings:Recording[];job?:RecordingJob;canRecord:boolean;readOnly:boolean};

function Source(props:{source:AudioInput}) {
  const t=createTranslator();
  return <Show when={props.source==="mic"} fallback={<Monitor class="speech-source" role="img" aria-label="Mac"/>}>
    <Mic class="speech-source" role="img" aria-label={t("マイク")}/>
  </Show>;
}

function Captions(props:{api:API;recording:string;source:RecordingJob["live"]}) {
  const t=createTranslator();
  const preview=recordingPreview(()=>props.api.captions({recording:props.recording}),300);
  return <section aria-label={t("ライブ字幕")} class="details live-captions">
    <b>{t("ライブ字幕（未確定）")}</b>
    <Show when={props.source!=="system"}><p data-waiting={!preview()?.mic}><Mic/> {preview()?.mic || t("マイクの発話を待っています")}</p></Show>
    <Show when={props.source!=="mic"}><p data-waiting={!preview()?.system}><Monitor/> {preview()?.system || t("Mac の音声を待っています")}</p></Show>
    <Show when={preview()?.translationUnavailable}><small role="status">{t("翻訳を利用できません。Mac の翻訳言語を確認してください。")}</small></Show>
  </section>;
}

function Confirmed(props:{api:API;recording:string}) {
  const t=createTranslator();
  const head=recordingPreview(()=>props.api.confirmedHead({recording:props.recording}).catch(()=>null),1000);
  const [target,move]=createSignal<"latest"|"hold"|ConfirmedCursor>("latest");
  const [page,show]=createSignal<ConfirmedPage>();
  const [pending,wait]=createSignal(false);
  const [error,fail]=createSignal(false);
  const [attempt,retry]=createSignal(0);
  const following=()=>target()==="latest";
  const last=()=>page()?.lines.at(-1)?.position;
  const newer=()=>page()?.newer || (head() ?? 0)>(last() ?? 0);
  let list!:HTMLDivElement,follow:ReturnType<typeof speechFollow>|undefined;
  createEffect(()=>[target(),following() ? head() : 0,props.recording,props.api,attempt()] as const,([to,position,recording,api])=>{
    wait(false);fail(false);
    if (to==="hold" || position==null) return;
    let active=true;
    wait(true);
    void api.confirmed({recording,cursor:to==="latest" ? undefined : to}).then(result=>{
      if (!active) return;
      wait(false);
      if (to!=="latest" || !follow?.reading()) show(result);
    },()=>{if (active) {wait(false);fail(true);}});
    return ()=>{active=false;};
  });
  createEffect(following,enabled=>{
    if (!enabled) return;
    const watcher=follow=speechFollow(list,()=>move("hold"));
    watcher.showLatest();
    list.addEventListener("scroll",watcher.reading);
    const observer=new ResizeObserver(watcher.align);
    observer.observe(list);observer.observe(list.firstElementChild!);
    return ()=>{follow=undefined;list.removeEventListener("scroll",watcher.reading);observer.disconnect();};
  });
  createEffect(page,()=>{if (follow) follow.showLatest();else list.scrollTop=0;});
  return <section class="confirmed-speech" aria-label={t("ライブ初版")} data-following={following() ? "true" : "false"}>
    <div class="speech-controls">
      <b>{t("確定した発話")}</b>
      <button disabled={pending() || !page()?.earlier} aria-label={t("最初の発話へ")} onClick={()=>move({direction:"after",position:0})}>{t("先頭へ")}</button>
      <button disabled={pending() || !page()?.earlier} aria-label={t("前の発話を表示")}
        onClick={()=>move({direction:"before",position:page()!.lines[0]!.position})}><ChevronLeft/></button>
      <button disabled={pending() || following() || !newer() || last()===undefined} aria-label={t("次の発話を表示")}
        onClick={()=>move({direction:"after",position:last()!})}><ChevronRight/></button>
      <button class="speech-follow" disabled={following() && last()===undefined} data-newer={!following() && newer()}
        onClick={()=>move(following() ? "hold" : "latest")}>
        {t(following() ? "自動スクロール中" : newer() ? "新しい発話へ" : "自動スクロールを再開")}
      </button>
    </div>
    <Show when={error()}><p role="alert">{t("発話を読み込めませんでした。")}<button onClick={()=>retry(n=>n+1)}>{t("再試行")}</button></p></Show>
    <Show when={head()===null}><p role="status">{t("最新の発話を再確認しています…")}</p></Show>
    <div class="speech-list" ref={list} tabindex={0} aria-busy={pending() ? "true" : "false"}>
      <div><For each={page()?.lines}>{line=><div class="speech-row"><Source source={line.source}/><p>{line.text}</p></div>}</For></div>
      <Show when={!error() && head()!==null && last()===undefined}><p class="speech-waiting">{t(page() ? "発話の確定を待っています" : "読み込み中…")}</p></Show>
    </div>
  </section>;
}

function Lines(props:{api:API;hit?:LineHit;id:string;revision:string;recording:string;editable:boolean;edit:(input:Correction)=>void}) {
  const t=createTranslator();
  const hit=untrack(()=>props.hit);
  const [history,move]=createSignal<LineCursor[]>([hit ? {ordinal:hit.ordinal,offset:Math.max(0,hit.offset-80)} : {ordinal:0,offset:0}]);
  const jumped=()=>!!(history()[0].ordinal || history()[0].offset);
  const [page,show]=createSignal<LinePage>();
  const [error,fail]=createSignal("");
  createEffect(()=>[history(),props.id,props.revision,props.api] as const,([cursors,id,revision,api])=>{
    let active=true;
    show(undefined);fail("");
    void api.lines({id,revision,cursor:cursors.at(-1)}).then(
      result=>{if (active) show(result);},reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;};
  });
  function load(button:HTMLElement,cursors:LineCursor[]) {
    button.closest('[role="tabpanel"]')?.scrollTo(0,0);
    move(cursors);
  }
  return <>
    <Show when={error()}><p role="alert">{error()}<button onClick={()=>move([...history()])}>{t("再試行")}</button></p></Show>
    <Show when={page()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{result=><>
      <Show when={jumped() || history().length>1 || result().next}>
        <div class="paging">
          <Show when={jumped()}><button onClick={e=>load(e.currentTarget,[{ordinal:0,offset:0}])}>{t("先頭へ")}</button></Show>
          <button disabled={history().length===1} onClick={e=>load(e.currentTarget,history().slice(0,-1))}>{t("前へ")}</button>
          <span aria-live="polite">{t(jumped() ? "検索位置から {0} ページ目" : "{0} ページ目",history().length)}</span>
          <button disabled={!result().next} onClick={e=>load(e.currentTarget,[...history(),result().next!])}>{t("次へ")}</button>
        </div>
      </Show>
      <For each={result().lines}>{(line,index)=>{
        const cursor=()=>history().at(-1)!;
        const start=()=>index()===0 ? cursor().offset : 0;
        const matches=()=>hit && hit.ordinal===cursor().ordinal+index() && hit.offset>=start() && hit.offset<start()+linePageCharacters;
        const editable=()=>props.editable && !(index()===0 && cursor().offset) &&
          !(index()===result().lines.length-1 && result().next?.offset);
        function edit() {
          if (editable()) props.edit({id:props.id,recording:props.recording,revision:props.revision,
            ordinal:cursor().ordinal+index(),text:line.text});
        }
        return <div class={line.source ? "line" : "legacy"} data-match={matches() ? "true" : undefined}>
          <Show when={line.source}>{source=><>
            {line.startMs===null ? <span/> : <time>{elapsed(line.startMs,"full")}</time>}<Source source={source()}/>
          </>}</Show>
          <p tabindex={editable() ? 0 : undefined} aria-description={editable() ? t("ダブルクリックまたは F2 で訂正") : undefined}
            onDblClick={edit} onKeyDown={event=>{if (event.key==="F2") edit();}}>{line.text}</p>
        </div>;
      }}</For>
    </>}</Show>
  </>;
}

function CorrectionDialog(props:{api:API;input:Correction;disabled:boolean;close:()=>void}) {
  const t=createTranslator();
  const [error,fail]=createSignal("");
  const [saving,lock]=createSignal(false);
  let dialog!:HTMLDialogElement,field!:HTMLTextAreaElement,writing=false;
  createEffect(()=>props.input.text,text=>{field.value=text;dialog.showModal();field.focus();return ()=>dialog.close();});
  async function save() {
    if (writing || props.disabled) return;
    writing=true;lock(true);fail("");
    try {
      await props.api.correctLine({...props.input,text:field.value});
      dialog.close();
    } catch (reason) {fail(requestError(reason));}
    finally {writing=false;lock(false);}
  }
  return <dialog ref={dialog} class="settings transcribe-dialog" aria-labelledby="correct-title" onClose={props.close}
    onCancel={event=>{if (writing) event.preventDefault();}}>
    <h2 id="correct-title">{t("発話の訂正")}</h2>
    <form class="details" data-unsaved onSubmit={event=>{event.preventDefault();void save();}}>
      <textarea ref={field} aria-label={t("発話の訂正")} readonly={saving()} required/>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <div class="actions">
        <button type="button" disabled={saving()} onClick={()=>dialog.close()}>{t("キャンセル")}</button>
        <button disabled={saving() || props.disabled}>{t("訂正を保存")}</button>
      </div>
    </form>
  </dialog>;
}

export function Transcript(props:Omit<Props,"hit"> & {query?:string}) {
  const t=createTranslator();
  const [result,show]=createSignal<{hit:LineHit|null}>();
  const [error,fail]=createSignal("");
  const [retry,reload]=createSignal(0);
  createEffect(()=>[props.id,props.query,retry()] as const,([id,query])=>{
    if (!query) return;
    let active=true;
    show(undefined);fail("");
    void props.api.locateLine({id,query}).then(hit=>{if (active) show({hit});},reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;};
  });
  return <Show when={props.query} fallback={<Sessions {...props}/>}>
    <Show when={result()} keyed fallback={error() ? <p role="alert">{error()} <button onClick={()=>reload(n=>n+1)}>{t("再試行")}</button></p>
      : <p role="status">{t("読み込み中…")}</p>}>
      {result=><Sessions {...props} hit={result.hit ?? undefined}/>}
    </Show>
  </Show>;
}

function Sessions(props:Props) {
  const t=createTranslator(),language=createLanguage();
  const [selected,select]=createSignal(untrack(()=>props.hit?.recording ?? props.initialRecording ?? ""));
  const [correction,edit]=createSignal<Correction>();
  const recording=()=>props.recordings.find(item=>item.id===selected()) ?? props.recordings.at(-1);
  return <>
    <Show when={props.recordings.length>1}>
      <select aria-label={t("開始日時を選択")} onChange={event=>select(event.currentTarget.value)}>
        <For each={props.recordings}>{item=><option value={item.id} selected={item.id===recording()?.id}>
          {new Date(item.created).toLocaleString(language(),{dateStyle:"short",timeStyle:"medium"})}
        </option>}</For>
      </select>
    </Show>
    <Show when={recording()?.id} keyed fallback={<div class="empty"><AudioLines/><b>{t("文字起こし")}</b>
      {t("録音を始めると、ここで会話を確認できます。")}{props.canRecord && <kbd>{t("⇧⌘R で録音")}</kbd>}</div>}>{id=>
      <Session {...props} recording={id} data={recording()!} edit={edit}/>}
    </Show>
    <Show when={correction()} keyed>{input=>
      <CorrectionDialog api={props.api} input={input} disabled={props.readOnly || !!props.job} close={()=>edit(undefined)}/>}
    </Show>
  </>;
}

function Session(props:Props & {recording:string;data:Recording;edit:(input:Correction)=>void}) {
  const t=createTranslator();
  const [version,select]=createSignal("");
  const [options,open]=createSignal(false);
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const revisions=()=>props.data.revisions;
  const revision=()=>revisions().find(r=>r.id===version()) ?? revisions()[0];
  const running=()=>props.job?.recording===props.recording ? props.job : undefined;
  const confirmed=()=>running()?.started!==undefined && running()?.phase!=="transcribing";
  const label=()=>t(props.data.failure ? "再試行" : revision() ? "再文字起こし" : "文字起こしを開始");
  async function act(task:()=>Promise<void>) {
    if (busy() || props.readOnly) return;
    lock(true);fail("");
    try {await task();select("");} catch (reason) {fail(requestError(reason));}
    finally {lock(false);}
  }
  return <>
    <div class="session transcript-actions">
      <Show when={revisions().length===1 && revision()?.live}><span>{t("ライブ初版")}</span></Show>
      <Show when={revisions().length>1}>
        <select aria-label={t("文字起こしの版")} disabled={busy()} onChange={e=>select(e.currentTarget.selectedIndex===0 ? "" : e.currentTarget.value)}>
          <For each={revisions()}>{r=><option value={r.id} selected={r.id===revision()?.id}>
            {t("第{0}版",r.number)}{r.live ? t("・ライブ初版") : ""}{r===revisions()[0] ? t("（現在）") : ""}{r.created ? "　"+date(r.created) : ""}
          </option>}</For>
        </select>
      </Show>
      <Show when={!props.readOnly}>
        <Show when={revision() && revision()!==revisions()[0]}>
          <button disabled={!!props.job || busy()} onClick={()=>act(()=>props.api.restoreTranscript({id:props.id,recording:props.recording,revision:revision()!.id}))}>{t("この版を復元")}</button>
        </Show>
        <Show when={running()?.phase==="transcribing"} fallback={<Show when={props.data.audio || props.data.audioProblem}>
          <button disabled={!!props.job || busy()} aria-haspopup="dialog" onClick={()=>open(true)}><RefreshCw/>{label()}</button>
        </Show>}>
          <button disabled={busy()} onClick={()=>act(()=>props.api.cancel({recording:props.recording}))}>{t("文字起こしを中止")}</button>
        </Show>
      </Show>
    </div>
    <Show when={options()}><Options api={props.api} data={props.data} label={label()} disabled={!!props.job || props.readOnly}
      close={()=>open(false)} start={input=>act(()=>props.api.transcribe({id:props.id,recording:props.recording,...input}))}/></Show>
    <Show when={props.data.failure}>{failure=><p class="notice">{failureMessage(failure())}{revision() && t("保存済みの版を表示しています。")}</p>}</Show>
    <Show when={props.data.missingTrack}>{track=><p class="notice">{t("{0}の音声を受信できませんでした。片方の音声のみ保存されています。",requestError(track()))}</p>}</Show>
    <Show when={props.data.audioProblem}>{message=><p role="alert">{requestError(message())}</p>}</Show>
    <Show when={props.data.interrupted && !props.data.audioProblem}><p class="notice">{t(props.data.audio ? "録音が中断されました。保存済みの音声を利用できます。" : "録音が中断されました。")}</p></Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <Show when={running()?.phase==="recording" && running()?.live && !running()?.captionOverlay?.ready}><Captions api={props.api} recording={props.recording} source={running()?.live}/></Show>
    <Show when={confirmed()}><Confirmed api={props.api} recording={props.recording}/></Show>
    <Show when={revision()?.id} keyed fallback={!confirmed() && <div class="empty"><AudioLines/><b>{t(running() ? phases[running()!.phase] : "文字起こしは未完了です")}</b>
      {running()?.phase==="recording" && t("停止後も保存した音声から文字起こしできます。")}</div>}>
      {id=><Lines api={props.api} id={props.id} revision={id} hit={props.hit?.revision===id ? props.hit : undefined} recording={props.recording}
        editable={!props.readOnly && !props.job && !busy() && id===revisions()[0]?.id} edit={props.edit}/>}
    </Show>
  </>;
}

function Options(props:{api:API;data:Recording;label:string;disabled:boolean;close:()=>void;
  start:(input:Pick<Parameters<Client["transcribe"]>[0],"locale"|"summarize"|"retryAttempt">)=>void}) {
  const t=createTranslator(),language=createLanguage();
  const [choices,show]=createSignal<string[]>([]);
  let dialog!:HTMLDialogElement;
  createEffect(()=>true,()=>{
    dialog.showModal();
    let active=true;
    void props.api.speechCatalog({}).then(result=>{if (active) show(result.choices);},()=>{});
    return ()=>{active=false;dialog.close();};
  });
  return <dialog ref={dialog} class="settings transcribe-dialog" aria-labelledby="transcribe-title" onClose={props.close}>
    <h2 id="transcribe-title">{props.label}</h2>
    <form class="details" onSubmit={event=>{
      event.preventDefault();
      if (props.disabled) return;
      const values=new FormData(event.currentTarget);
      const choice=String(values.get("locale"));
      props.start({summarize:values.has("summarize"),...choice==="previous" ? {retryAttempt:props.data.failure?.attempt} : {locale:choice || undefined}});
      dialog.close();
    }}>
      <label>{t("今回の認識言語")}
        <select name="locale">
          <Show when={props.data.failure}>{failure=><option value="previous" selected>{t("前回の条件 ·")} {failure().languageDetection==="off" ? failure().locale : t("自動判定")}</option>}</Show>
          <option value="">{t("現在の録音設定")}</option><option value="auto">{t("区間ごとに自動判定")}</option>
          <For each={choices()}>{locale=><option value={locale}>{new Intl.DisplayNames(language(),{type:"language"}).of(locale)}</option>}</For>
        </select>
      </label>
      <Show when={props.data.audio}><small>{t("自動判定では、録音音声を約20秒ごとに区切り、この Mac にある候補から区間ごとに1言語を選びます。")}</small></Show>
      <label><input type="checkbox" name="summarize"/>{t("完了後に AI で要約を再生成する")}</label>
      <div class="actions"><button type="button" onClick={()=>dialog.close()}>{t("キャンセル")}</button>
        <button disabled={props.disabled}>{t("開始")}</button></div>
    </form>
  </dialog>;
}
