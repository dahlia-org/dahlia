import { requestError, translate } from "./language";
import { useEffect, useState } from "react";
import type { Client, State } from "../contract/api";
import type { PendingRecording } from "../contract/media";
import { failureMessage } from "./transcription";
import { date } from "./time";

type Props = {
  api: Client;
  state: State;
  act: (request: Promise<void>) => Promise<void>;
  openRecording: (target: PendingRecording) => void;
};

export function TranscriptionNotice({api, state, act, openRecording}: Props) {
  const item = state.transcriptionNotice;
  if (!item?.failure) return null;
  const {attempt} = item.failure;
  return <div className="active-job" role="status">
    <button className="return" onClick={()=>openRecording(item)}>
      <span className="truncate">{item.title}</span>{failureMessage(item.failure)}
    </button>
    <button onClick={()=>act(api.dismissTranscription({attempt}))}>{translate("通知を閉じる")}</button>
  </div>;
}

export function PendingRecordings({api, state, act, openRecording}: Props) {
  const [offset, setOffset] = useState(0);
  const [page, setPage] = useState<Awaited<ReturnType<Client["pendingRecordings"]>>>();
  const [error, setError] = useState("");
  useEffect(()=>{
    let active = true;
    api.pendingRecordings({offset}).then(result=>{
      if (!active) return;
      setError("");
      if (!result.items.length && offset) setOffset(0);
      else setPage(result);
    }).catch(reason=>{if (active) setError(String(reason));});
    return ()=>{active = false;};
  },[api, state.pendingRevision, offset]);
  if (error) return <p role="alert">{requestError(error)}</p>;
  if (!page?.items.length) return null;
  return <section aria-label={translate("未処理の録音")}>
    <h3>{translate("未処理の録音")}</h3>
    {page.items.map(item=><div key={item.recording} className="pending-recording">
      <button className="row" onClick={()=>openRecording(item)}>
        <bdi className="truncate">{item.title}</bdi>
        <small>{date(item.created)} · {item.failure ? failureMessage(item.failure) : translate("未処理")}</small>
      </button>
      <button disabled={!!state.job} onClick={()=>act(api.transcribe({
        id:item.id, recording:item.recording, retryAttempt:item.failure?.attempt,
      }))}>{item.failure ? translate("再試行") : translate("文字起こし")}</button>
    </div>)}
    {(offset > 0 || page.more) && <div className="paging">
      <button disabled={!offset} onClick={()=>setOffset(offset-10)}>{translate("前へ")}</button>
      <button disabled={!page.more} onClick={()=>setOffset(offset+10)}>{translate("次へ")}</button>
    </div>}
  </section>;
}
