import {memo, useState, useEffect} from "react";
import {AudioLines, Mic, Monitor, RefreshCw} from "lucide-react";
import type {Client, Job, Recording, LineCursor, LinePage} from "../contract/api";
import {date, elapsed, phases} from "./time";

const Lines = memo(function Lines({api,id,revision}:{api:Client; id:string; revision:string}) {
  const [history, setHistory] = useState<LineCursor[]>([{ordinal:0,offset:0}]);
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

  if (error) return <p role="alert">{error}<button onClick={e => load(e.currentTarget,[...history])}>再試行</button></p>;
  if (!page) return <p role="status">読み込み中…</p>;
  const {lines,next} = page;
  return <>
    {(history.length > 1 || next) && <div className="paging">
      <button disabled={history.length === 1} onClick={e => load(e.currentTarget,history.slice(0,-1))}>前へ</button>
      <span aria-live="polite">{history.length} ページ目</span>
      <button disabled={!next} onClick={e => next && load(e.currentTarget,[...history,next])}>次へ</button>
    </div>}
    {lines.map((line,i) => <div key={i} className={line.source ? "line" : "legacy"}>
      {line.source && <div>
        <span>{line.source === "mic" ? <><Mic/>マイク</> : <><Monitor/>Mac</>}</span>
        {line.startMs !== null && <time>{elapsed(line.startMs)}</time>}
      </div>}
      <p>{line.text}</p>
    </div>)}
  </>;
});

type Props = {
  api:Client; id:string; recordings:Recording[]; job?: Job; retry:(recording:string)=>void;
};

export function Transcript({api,id,recordings,job,retry}: Props) {
  const [selected,setSelected] = useState("");
  const [version,setVersion] = useState("");
  const recording = recordings.find(r => r.id === selected) ?? recordings.at(-1);
  if (!recording) return <div className="empty"><AudioLines/><b>文字起こし</b>
    録音を停止すると、ここに文字起こしが表示されます。</div>;
  const revisions = recording.revisions;
  const revision = revisions.find(r => r.id === version) ?? revisions[0];
  const running = job?.recording === recording.id;
  return <>
    <div className="session">
      {recordings.length === 1 ? <b>録音 1</b> :
        <select aria-label="録音を選択" value={recording.id} onChange={e => {
          setSelected(e.target.value); setVersion("");
        }}>{recordings.map((r,i) => <option key={r.id} value={r.id}>録音 {i+1}</option>)}</select>}
      <span>{date(recording.created)}</span>
      {revisions.length > 1 && <select aria-label="文字起こしの版" value={revision?.id} onChange={e => setVersion(e.target.value)}>
        {revisions.map((r,i) => <option key={r.id} value={r.id}>
          第{revisions.length-i}版{i === 0 ? "（最新）" : ""}{r.created ? "　"+date(r.created) : ""}
        </option>)}
      </select>}
      {recording.audio && !recording.audioProblem && <button disabled={!!job} onClick={() => {setVersion(""); retry(recording.id);}}>
        <RefreshCw/>{revision ? "再文字起こし" : "文字起こしを開始"}
      </button>}
    </div>
    {recording.missingTrack && <p className="notice">{recording.missingTrack}の音声を受信できませんでした。片方の音声のみ保存されています。</p>}
    {recording.audioProblem && <p role="alert">{recording.audioProblem}</p>}
    {recording.interrupted && !recording.audioProblem && <p className="notice">録音が中断されました。保存済みの音声を利用できます。</p>}
    {revision ? <Lines api={api} id={id} key={revision.id} revision={revision.id}/> :
      <div className="empty"><AudioLines/><b>{running ? phases[job.phase] : "文字起こしは未完了です"}</b>
      {running && job.phase === "recording" && "停止後にこの Mac で文字起こしを生成します。"}</div>}
  </>;
}
