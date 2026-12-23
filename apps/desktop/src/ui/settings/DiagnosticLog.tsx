import { ArrowDownToLine, Check, Copy, Pause, Play, RefreshCw, Search, TriangleAlert } from "lucide-react";
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { DiagnosticRequests } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";
import { ConfirmButton } from "../ConfirmButton";
import { translate, useDisplayLanguage } from "../language";
import { diagnosticRows, filterLog } from "./diagnostic-entries";
import { useDiagnosticLog } from "./use-diagnostic-log";

export function DiagnosticLog({api}: {api: RequestClient<DiagnosticRequests>}) {
  const {snapshot, failed, paused, setPaused, refresh, clear, clearing} = useDiagnosticLog(api);
  const [query, search] = useState("");
  const [issues, setIssues] = useState(false);
  const [following, follow] = useState(true);
  const [copyState, setCopyState] = useState<"copied" | "failed">();
  const list = useRef<HTMLDivElement>(null);
  const filter = useRef<HTMLInputElement>(null);
  const language = useDisplayLanguage();
  const rows = useMemo(() => diagnosticRows(snapshot?.entries ?? [], language), [snapshot, language]);
  const visible = useMemo(() => filterLog(rows, query, issues), [rows, query, issues]);
  useLayoutEffect(() => {
    if (following && list.current) list.current.scrollTop = list.current.scrollHeight;
  }, [following, visible]);
  useEffect(() => {
    if (!copyState) return;
    const timer = window.setTimeout(() => setCopyState(undefined), 2200);
    return () => window.clearTimeout(timer);
  }, [copyState]);

  async function copy() {
    try {
      await api.copyDiagnosticLog({text:visible.map(row => row.text).join("\n")});
      setCopyState("copied");
    } catch { setCopyState("failed"); }
  }

  const pauseLabel = translate(paused ? "再開" : "一時停止");
  return <div className="diagnostic-log" onKeyDown={event => {
    if (!event.metaKey || event.key.toLowerCase() !== "f" || event.nativeEvent.isComposing) return;
    event.preventDefault();
    event.stopPropagation();
    filter.current?.focus();
    filter.current?.select();
  }}>
    <p>{translate("この Mac に直近 2,000 件の動作を保存します。会議の内容やアカウント情報は含みません。")}</p>
    <div className="diagnostic-filters">
      <label><Search/><input type="search" value={query} ref={filter} aria-label={translate("ログを検索")} placeholder={translate("ログを検索")}
        onChange={event => search(event.target.value)} onKeyDown={event => {
          if (event.nativeEvent.isComposing) return;
          if (event.key === "Enter") event.preventDefault();
          if (event.key === "Escape" && query) { event.preventDefault(); event.stopPropagation(); search(""); }
        }}/></label>
      <button type="button" aria-pressed={issues} onClick={() => setIssues(!issues)}><TriangleAlert/>{translate("問題のみ")}</button>
      <button type="button" aria-label={pauseLabel} aria-pressed={paused} onClick={() => setPaused(!paused)}>{paused ? <Play/> : <Pause/>}</button>
      <button type="button" disabled={clearing} aria-label={translate("再読込")} onClick={refresh}><RefreshCw/></button>
    </div>
    <div ref={list} className="diagnostic-list" role="region" tabIndex={0} aria-label={translate("アプリログ")} onScroll={event => {
      const {scrollHeight, scrollTop, clientHeight} = event.currentTarget;
      follow(scrollHeight - scrollTop - clientHeight < 5);
    }}>
      {visible.length === 0 && <p>{!snapshot && !failed ? translate("読み込み中…") : rows.length ? translate("該当するログはありません。") : translate("ログはありません。")}</p>}
      {visible.map(({time, message, issue}, index) => <div className="diagnostic-entry" key={index} data-issue={issue}>
        <time>{time}</time><span>{issue && <TriangleAlert/>}{message}</span>
      </div>)}
    </div>
    <div className="diagnostic-toolbar">
      <small>{translate("{0} / {1} 件", visible.length, rows.length)}</small>
      <button type="button" aria-pressed={following} onClick={() => follow(!following)}><ArrowDownToLine/>{translate("最新に追従")}</button>
      <button type="button" disabled={!visible.length || clearing} aria-description={translate("表示中のログをコピー")} onClick={copy}>
        {copyState === "copied" ? <><Check/>{translate("コピーしました")}</> : <><Copy/>{translate("コピー")}</>}
      </button>
      <ConfirmButton disabled={!rows.length || clearing} label={translate("ログを消去")} accept={clear}
        message={translate("検索で非表示の分を含め、この Mac のアプリログをすべて消去します。会議や録音は削除されません。")}/>
    </div>
    {failed && <p role="alert">{translate(failed === "read" ? "ログを読み込めませんでした。" : "ログを消去できませんでした。")}</p>}
    {snapshot?.temporary && <p role="alert">{translate("ディスクに保存できません。以前のログが残っている可能性があります。")}</p>}
    {copyState === "failed" && <p role="alert">{translate("ログをコピーできませんでした。")}</p>}
  </div>;
}
