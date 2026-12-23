import { ArrowDownToLine, ArrowUpToLine, ChevronLeft, ChevronRight, Pause } from "lucide-react";
import { SpeechSource } from "./SpeechSource";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import type { Client } from "../contract/api";
import type { ConfirmedCursor, ConfirmedPage } from "../contract/media";
import { translate } from "./language";
import { useRecordingPreview } from "./useRecordingPreview";
import { speechFollow } from "./speech-follow";
import { latestRequest } from "./workspace-changes";

type SpeechReader = Pick<Client, "confirmed" | "confirmedHead">;
type Target = "latest" | "hold" | ConfirmedCursor;

function useConfirmedPage(api: SpeechReader, recording: string, reading: () => boolean) {
  const [page,setPage] = useState<ConfirmedPage>();
  const [target,move] = useState<Target>("latest");
  const [pending,setPending] = useState(false);
  const [failed,setFailed] = useState(false);
  const [attempt,retry] = useState(0);
  const [request] = useState(latestRequest);
  const head = useRecordingPreview(input => api.confirmedHead(input).catch(() => null),recording,1000);
  const following = target === "latest";
  const revision = following ? head : 0;

  useEffect(() => {
    if (target === "hold" || revision == null) {
      setPending(false);
      return;
    }
    setPending(true);
    setFailed(false);
    void request.run(() => api.confirmed({recording, cursor:target === "latest" ? undefined : target}),
      result => {
        if (target === "latest" && reading()) return;
        setPage(result);
        setPending(false);
      },
      () => { setFailed(true); setPending(false); });
    return request.cancel;
  },[api,recording,target,revision,attempt,request,reading]);

  const hold = useCallback(() => {
    request.cancel();
    move("hold");
    setPending(false);
    setFailed(false);
  },[request]);

  const latest = page?.lines.at(-1)?.position ?? 0;
  const newer = !!page?.newer || (head ?? 0) > latest;
  return {page,following,newer,pending,failed,offline:head === null,move,hold,paging:typeof target === "object",retry:() => retry(attempt+1)};
}

export function ConfirmedSpeech({api,recording}: {api:SpeechReader; recording:string}) {
  const follower = useRef<ReturnType<typeof speechFollow> | null>(null);
  const reading = useCallback(() => follower.current?.reading() ?? false, []);
  const reader = useConfirmedPage(api,recording,reading);
  const {page,following,newer,pending,move,hold} = reader;
  const list = useRef<HTMLDivElement>(null);
  const first = page?.lines[0], last = page?.lines.at(-1);
  useLayoutEffect(() => {
    const view = list.current;
    if (!view || !following) return;
    const follow = speechFollow(view,hold);
    follower.current = follow;
    follow.showLatest();
    view.addEventListener("scroll",follow.reading);
    const observer = new ResizeObserver(follow.align);
    observer.observe(view);
    observer.observe(view.firstElementChild!);
    return () => {
      follower.current = null;
      view.removeEventListener("scroll",follow.reading);
      observer.disconnect();
    };
  },[following,hold]);
  useLayoutEffect(() => {
    follower.current?.showLatest();
    if (list.current && reader.paging) list.current.scrollTop = 0;
  },[page]);

  return <section className="confirmed-speech" aria-label={translate("ライブ初版")} data-following={following}>
    <div className="speech-controls">
      <b>{translate("確定した発話")}</b>
      <button disabled={pending || !page?.earlier} aria-label={translate("最初の発話へ")}
        onClick={() => move({direction:"after",position:0})}><ArrowUpToLine/></button>
      <button disabled={pending || !page?.earlier} aria-label={translate("前の発話を表示")}
        onClick={() => first && move({direction:"before",position:first.position})}><ChevronLeft/></button>
      <button disabled={pending || following || !newer} aria-label={translate("次の発話を表示")}
        onClick={() => last && move({direction:"after",position:last.position})}><ChevronRight/></button>
      {following ? <button className="speech-follow" disabled={!last} onClick={hold} aria-description={translate("発話の自動スクロールを停止")}>
        <Pause/>{translate("自動スクロール中")}</button> :
        <button className="speech-follow" data-newer={newer} onClick={() => move("latest")}>
          <ArrowDownToLine/>{translate(newer ? "新しい発話へ" : "自動スクロールを再開")}</button>}
    </div>
    {reader.failed ? <div role="alert">{translate("発話を読み込めませんでした。")}
      <button onClick={reader.retry}>{translate("再試行")}</button></div> :
      reader.offline && <div role="status">{translate("最新の発話を再確認しています…")}</div>}
    <div className="speech-list" ref={list} tabIndex={0} aria-busy={pending}>
      <div>{page?.lines.map(line => <div className="speech-row" key={line.position}>
        <SpeechSource source={line.source}/>
        <p>{line.text}</p>
      </div>)}</div>
      {!last && !reader.failed && !reader.offline && <p className="speech-waiting">{translate(page ? "発話の確定を待っています" : "読み込み中…")}</p>}
    </div>
  </section>;
}
