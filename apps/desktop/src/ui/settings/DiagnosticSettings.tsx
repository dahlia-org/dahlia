import { ArrowDownToLine, AudioLines, Check, Copy, Logs, Pause, Play, RefreshCw, Search, TriangleAlert } from "@lucide/solid";
import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import type { DiagnosticRequests, DiagnosticSnapshot } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";
import { Confirm } from "../ConfirmButton";
import { createLanguage, createTranslator } from "../language";
import { diagnosticRows, filterLog } from "./diagnostic-entries";
import { AudioUsageView } from "./AudioUsageView";
import "./diagnostics.css";

type Props={api:RequestClient<DiagnosticRequests>};

export function DiagnosticSettings({api}:Props) {
  const t=createTranslator();
  const [audio,selectAudio]=createSignal(false);
  return <div class="diagnostic-center">
    <h2>{t("診断")}</h2>
    <div class="diagnostic-mode" role="group" aria-label={t("診断")}>
      <button type="button" aria-pressed={audio() ? "false" : "true"} onClick={()=>selectAudio(false)}><Logs/>{t("アプリログ")}</button>
      <button type="button" aria-pressed={audio() ? "true" : "false"} onClick={()=>selectAudio(true)}><AudioLines/>{t("音声の使用状況")}</button>
    </div>
    {audio() ? <AudioUsageView api={api}/> : <DiagnosticLog api={api}/>}
  </div>;
}

function DiagnosticLog({api}:Props) {
  const t=createTranslator(),language=createLanguage();
  const [snapshot,show]=createSignal<DiagnosticSnapshot>();
  const [failed,report]=createSignal<"read"|"clear">();
  const [clearing,setClearing]=createSignal(false);
  const [paused,pause]=createSignal(false);
  const [reload,refresh]=createSignal(0);
  const [query,search]=createSignal("");
  const [issues,setIssues]=createSignal(false);
  const [following,follow]=createSignal(true);
  const [copyState,setCopyState]=createSignal<"copied"|"failed">();
  let list!:HTMLDivElement,filter!:HTMLInputElement;
  const rows=createMemo(()=>diagnosticRows(snapshot()?.entries ?? [],language()));
  const visible=createMemo(()=>filterLog(rows(),query(),issues()));
  createEffect(()=>following() && visible(),items=>{if (items) list.scrollTop=list.scrollHeight;});
  createEffect(copyState,value=>{
    if (!value) return;
    const timer=setTimeout(()=>setCopyState(undefined),2200);
    return ()=>clearTimeout(timer);
  });
  let requested=0;
  createEffect(()=>({paused:paused(),clearing:clearing(),reload:reload()}),mode=>{
    if (mode.clearing) return;
    let cancelled=false,timer:ReturnType<typeof setTimeout>|undefined;
    async function read() {
      try {
        const result=await api.diagnosticLog({revision:untrack(snapshot)?.revision});
        if (cancelled) return;
        if (result) show(result);
        report(last=>last==="read" ? undefined : last);
      } catch {if (!cancelled) report("read");}
      if (!cancelled && !mode.paused) timer=setTimeout(read,1000);
    }
    if (!mode.paused || requested!==mode.reload) void read();
    requested=mode.reload;
    return ()=>{cancelled=true;clearTimeout(timer);};
  });
  async function clear() {
    setClearing(true);
    try {show(await api.clearDiagnosticLog({}));report(undefined);}
    catch {report("clear");}
    finally {setClearing(false);}
  }
  async function copy() {
    try {
      await api.copyDiagnosticLog({text:visible().map(row=>row.text).join("\n")});
      setCopyState("copied");
    } catch {setCopyState("failed");}
  }
  return <div class="diagnostic-log" onKeyDown={event=>{
    if (!event.metaKey || event.key.toLowerCase()!=="f" || event.isComposing || event.keyCode===229) return;
    event.preventDefault();event.stopPropagation();filter.focus();filter.select();
  }}>
    <p>{t("この Mac に直近 2,000 件の動作を保存します。会議の内容やアカウント情報は含みません。")}</p>
    <div class="diagnostic-filters">
      <label><Search/><input type="search" value={query()} ref={filter} aria-label={t("ログを検索")} placeholder={t("ログを検索")}
        onInput={event=>search(event.currentTarget.value)} onKeyDown={event=>{
          if (event.isComposing || event.keyCode===229) return;
          if (event.key==="Enter") event.preventDefault();
          if (event.key==="Escape" && query()) {event.preventDefault();event.stopPropagation();search("");}
        }}/></label>
      <button type="button" aria-pressed={issues() ? "true" : "false"} onClick={()=>setIssues(!issues())}><TriangleAlert/>{t("問題のみ")}</button>
      <button type="button" aria-label={t(paused() ? "再開" : "一時停止")} aria-pressed={paused() ? "true" : "false"} onClick={()=>pause(!paused())}>{paused() ? <Play/> : <Pause/>}</button>
      <button type="button" disabled={clearing()} aria-label={t("再読込")} onClick={()=>refresh(n=>n+1)}><RefreshCw/></button>
    </div>
    <div ref={list} class="diagnostic-list" role="region" tabindex={0} aria-label={t("アプリログ")} onScroll={event=>{
      const {scrollHeight,scrollTop,clientHeight}=event.currentTarget;
      follow(scrollHeight-scrollTop-clientHeight<5);
    }}>
      <For each={visible()} fallback={<p>{!snapshot() && !failed() ? t("読み込み中…") : rows().length ? t("該当するログはありません。") : t("ログはありません。")}</p>}>
        {row=><div class="diagnostic-entry" data-issue={String(row.issue)}>
          <time>{row.time}</time><span>{row.issue && <TriangleAlert/>}{row.message}</span>
        </div>}
      </For>
    </div>
    <div class="diagnostic-toolbar">
      <small>{t("{0} / {1} 件",visible().length,rows().length)}</small>
      <button type="button" aria-pressed={following() ? "true" : "false"} onClick={()=>follow(!following())}><ArrowDownToLine/>{t("最新に追従")}</button>
      <button type="button" disabled={!visible().length || clearing()} aria-description={t("表示中のログをコピー")} onClick={copy}>
        {copyState()==="copied" ? <><Check/>{t("コピーしました")}</> : <><Copy/>{t("コピー")}</>}
      </button>
      <Confirm disabled={!rows().length || clearing()} label={t("ログを消去")} run={clear}
        message={t("検索で非表示の分を含め、この Mac のアプリログをすべて消去します。会議や録音は削除されません。")}/>
    </div>
    <Show when={failed()}><p role="alert">{t(failed()==="read" ? "ログを読み込めませんでした。" : "ログを消去できませんでした。")}</p></Show>
    <Show when={snapshot()?.temporary}><p role="alert">{t("ディスクに保存できません。以前のログが残っている可能性があります。")}</p></Show>
    <Show when={copyState()==="failed"}><p role="alert">{t("ログをコピーできませんでした。")}</p></Show>
  </div>;
}
