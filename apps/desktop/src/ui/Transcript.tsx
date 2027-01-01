import { language, requestError, translate, useDisplayLanguage } from "./language";
import {type ReactNode, type Ref, memo, useState, useEffect, useLayoutEffect, useRef} from "react";
import {AudioLines, RefreshCw} from "lucide-react";
import { clickedBackdrop } from "./dialog-backdrop";
import { SpeechSource } from "./SpeechSource";
import type { Client } from "../contract/api";
import { linePageCharacters } from "../contract/media";
import type { LineCursor, LineHit, LinePage, Recording, RecordingJob } from "../contract/media";
import { ConfirmedSpeech } from "./ConfirmedSpeech";
import {date, elapsed, phases} from "./time";
import {RetrySpeechOptions} from "./SpeechOptions";
import {failureMessage} from "./transcription";

type LineProps = {correctionInput:Ref<HTMLTextAreaElement>; editing?:number; setEditing:(index?:number)=>void; api: Client; id: string; recording: string; revision: string; editable: boolean; hit?:LineHit};

function SpeechTime({offset}: {offset:number|null}) {
  return offset === null ? <span/> : <time>{elapsed(offset,"full")}</time>;
}

const Lines = memo(function Lines({correctionInput,editing,setEditing,api,id,recording,revision,editable,hit}: LineProps) {
  useDisplayLanguage();
  const [saving,setSaving] = useState(false);
  const [saveError,setSaveError] = useState("");
  const [history, setHistory] = useState<LineCursor[]>(()=>[hit ? {ordinal:hit.ordinal,offset:Math.max(0,hit.offset-80)} : {ordinal:0,offset:0}]);
  const [page, setPage] = useState<LinePage>();
  const [error, setError] = useState("");
  useEffect(() => {
    let cancelled = false;
    api.lines({id,revision,cursor:history.at(-1)}).then(result => {
      if (!cancelled) setPage(result);
    }).catch(e => { if (!cancelled) setError(String(e)); });
    return () => { cancelled = true; };
  }, [api,id,revision,history]);

  function load(button: HTMLButtonElement, cursors: LineCursor[]) {
    button.closest('[role="tabpanel"]')?.scrollTo(0,0);
    setPage(undefined);
    setError("");
    setHistory(cursors);
  }

  if (error) return <p role="alert">{error}<button onClick={e => load(e.currentTarget,[...history])}>{translate("再試行")}</button></p>;
  if (!page) return <p role="status">{translate("読み込み中…")}</p>;
  const {lines,next} = page;
  const cursor = history.at(-1)!;
  const jumped = !!(history[0]?.ordinal || history[0]?.offset);
  return <>
    {saveError && <p role="alert">{saveError}</p>}
    {(jumped || history.length > 1 || next) && <div className="paging">
      {jumped && <button disabled={editing !== undefined} onClick={e=>load(e.currentTarget,[{ordinal:0,offset:0}])}>{translate("先頭へ")}</button>}
      <button disabled={editing !== undefined || history.length === 1} onClick={e => load(e.currentTarget,history.slice(0,-1))}>{translate("前へ")}</button>
      <span aria-live="polite">{translate(jumped ? "検索位置から {0} ページ目" : "{0} ページ目", history.length)}</span>
      <button disabled={editing !== undefined || !next} onClick={e => next && load(e.currentTarget,[...history,next])}>{translate("次へ")}</button>
    </div>}
    {lines.map((line,index) => {
      const ordinal = cursor.ordinal + index;
      const start = index === 0 ? cursor.offset : 0;
      const match = hit?.ordinal === ordinal && hit.offset >= start && hit.offset < start + linePageCharacters;
      const complete = !start && !(index === lines.length - 1 && next?.offset);
      const edit = editable && !saving && complete && editing === undefined ? () => setEditing(index) : undefined;
      return <div key={ordinal} className={line.source ? "line" : "legacy"} data-match={match}>
        {line.source && <><SpeechTime offset={line.startMs}/><SpeechSource source={line.source}/></>}
        {editing === index ? <form className="details" data-unsaved onSubmit={event => {
          event.preventDefault();
          if (saving || !editable) return;
          const text = String(new FormData(event.currentTarget).get("text"));
          setSaving(true);
          setSaveError("");
          void api.correctLine({id,recording,revision,ordinal,text}).then(() => setEditing(undefined)).catch(reason => {
            setSaving(false);
            setSaveError(requestError(reason));
          });
        }}>
          <textarea ref={correctionInput} readOnly={saving} autoFocus name="text" aria-label={translate("発話の訂正")} defaultValue={line.text} required/>
          <div className="actions">
            <button disabled={!editable || saving}>{translate("訂正を保存")}</button>
            <button type="button" disabled={saving} onClick={() => { setEditing(undefined); setSaveError(""); }}>{translate("キャンセル")}</button>
          </div>
        </form> : <p tabIndex={edit ? 0 : undefined} aria-description={edit ? translate("ダブルクリックまたは F2 で訂正") : undefined}
          onDoubleClick={edit} onKeyDown={event=>{if (event.key === "F2") edit?.();}}>{line.text}</p>}
      </div>;
    })}
  </>;
});

function TranscribeDialog({label,close,children}: {label:string; close:()=>void; children:ReactNode}) {
  const dialog = useRef<HTMLDialogElement>(null);
  useLayoutEffect(() => { dialog.current?.showModal(); }, []);
  return <dialog ref={dialog} className="settings transcribe-dialog" aria-labelledby="transcribe-title" onClose={close}
    onClick={event => { if (clickedBackdrop(event)) event.currentTarget.close(); }}>
    <h2 id="transcribe-title">{label}</h2>
    {children}
  </dialog>;
}

type Props = {
  canRecord: boolean; switching:boolean; correctionInput:LineProps["correctionInput"];
  initialRecording?: string;
  api:Client; id:string; recordings:Recording[]; job?: RecordingJob; hit?:LineHit|null; retry:(params:Parameters<Client["transcribe"]>[0])=>void;
};

export function Transcript({switching,correctionInput,api,id,recordings,job,retry,hit,initialRecording,canRecord}: Props) {
  const [error,setError] = useState("");
  const [selected,setSelected] = useState(hit?.recording ?? initialRecording ?? "");
  const [correction,setCorrection] = useState<{revision:string;index:number}>();
  const [version,setVersion] = useState("");
  const [options,setOptions] = useState("");
  const recording = recordings.find(r => r.id === selected) ?? recordings.at(-1);
  if (!recording) return <div className="empty"><AudioLines/><b>{translate("文字起こし")}</b>
    {translate("録音を始めると、ここで会話を確認できます。")}{canRecord && <kbd>{translate("⇧⌘R で録音")}</kbd>}</div>;
  const revisions = recording.revisions;
  const revision = revisions.find(r => r.id === version) ?? revisions[0];
  if (correction && correction.revision !== revision?.id) setCorrection(undefined);
  const editing = correction?.index;
  const running = job?.recording === recording.id;
  const readingLive = running && job.started !== undefined && job.phase !== "transcribing";
  const label = recording.failure ? translate("再試行") : revision ? translate("再文字起こし") : translate("文字起こしを開始");
  return <>
    <div className="session transcript-actions">
      {recordings.length > 1 && <select disabled={editing !== undefined} aria-label={translate("開始日時を選択")} value={recording.id} onChange={e => {
          setSelected(e.target.value); setVersion("");
        }}>{recordings.map(item => <option key={item.id} value={item.id}>
          {new Date(item.created).toLocaleString(language(),{dateStyle:"short",timeStyle:"medium"})}
        </option>)}</select>}
      {revisions.length===1 && !!revision?.live && <span>{translate("ライブ初版")}</span>}
      {revisions.length > 1 && <select disabled={editing !== undefined} aria-label={translate("文字起こしの版")} value={revision?.id} onChange={e => setVersion(e.target.selectedIndex === 0 ? "" : e.target.value)}>
        {revisions.map((r,i) => <option key={r.id} value={r.id}>
          {translate("第{0}版", r.number)}{r.live ? translate("・ライブ初版") : ""}{i === 0 ? translate("（現在）") : ""}{r.created ? "　"+date(r.created) : ""}
        </option>)}
      </select>}
      {revision && revision !== revisions[0] && <button disabled={!!job} onClick={() => {
        void api.restoreTranscript({id,recording:recording.id,revision:revision.id}).then(() => {
          setVersion(""); setError("");
        }).catch(reason => setError(String(reason)));
      }}>{translate("この版を復元")}</button>}
      {(recording.audio || recording.audioProblem) && <button disabled={!!job || editing !== undefined} aria-haspopup="dialog" onClick={() => setOptions(recording.id)}>
        <RefreshCw/>{label}
      </button>}
    </div>
    {options===recording.id && <TranscribeDialog label={label} close={()=>setOptions("")}>
      <form method="dialog" className="details" onSubmit={event=>{
        const values = new FormData(event.currentTarget);
        const choice = String(values.get("locale"));
        setVersion("");
        retry({id, recording:recording.id, summarize:values.has("summarize"),
          ...choice === "previous" ? {retryAttempt:recording.failure?.attempt} : {locale:choice || undefined}});
      }}>
        <label>{translate("今回の認識言語")}
          <select name="locale" defaultValue={recording.failure ? "previous" : ""}>
            {recording.failure && <option value="previous">{translate("前回の条件 ·")} {recording.failure.languageDetection === "off" ? recording.failure.locale : translate("自動判定")}</option>}
            <option value="">{translate("現在の録音設定")}</option><option value="auto">{translate("区間ごとに自動判定")}</option>
            <RetrySpeechOptions api={api}/>
          </select>
        </label>
        {recording.audio && <small>{translate("自動判定では、録音音声を約20秒ごとに区切り、この Mac にある候補から区間ごとに1言語を選びます。")}</small>}
        <label><input type="checkbox" name="summarize"/>{translate("完了後に AI で要約を再生成する")}</label>
        <div className="actions">
          <button type="button" onClick={event=>event.currentTarget.closest("dialog")?.close()}>{translate("キャンセル")}</button>
          <button disabled={!!job || editing !== undefined}>{translate("開始")}</button>
        </div>
      </form>
    </TranscribeDialog>}
    {recording.failure && <p className="notice">{failureMessage(recording.failure)}{revision && translate("保存済みの版を表示しています。")}</p>}
    {recording.missingTrack && <p className="notice">{translate("{0}の音声を受信できませんでした。片方の音声のみ保存されています。",requestError(recording.missingTrack))}</p>}
    {recording.audioProblem && <p role="alert">{requestError(recording.audioProblem)}</p>}
    {recording.interrupted && !recording.audioProblem && <p className="notice">{recording.audio
      ? translate("録音が中断されました。保存済みの音声を利用できます。")
      : translate("録音が中断されました。")}</p>}
    {error && <p role="alert">{requestError(error)}</p>}
    {readingLive && <ConfirmedSpeech key={recording.id} api={api} recording={recording.id}/>}
    {revision ? <Lines correctionInput={correctionInput} editing={editing} setEditing={index=>{
        if (index === undefined) setCorrection(current=>current?.revision === revision.id ? undefined : current);
        else setCorrection({revision:revision.id,index});
      }}
      api={api} id={id} key={revision.id} revision={revision.id} recording={recording.id}
      hit={hit?.revision===revision.id ? hit : undefined} editable={!switching && !job && revision === revisions[0]}/> :
      !readingLive && <div className="empty"><AudioLines/><b>{running ? translate(phases[job.phase]) : translate("文字起こしは未完了です")}</b>
      {running && job.phase === "recording" && translate("停止後も保存した音声から文字起こしできます。")}</div>}
  </>;
}
