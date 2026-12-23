import { useEffect, useRef, useState } from "react";
import { FolderInput, Sparkles, Star, Trash2 } from "lucide-react";
import type { SummaryStyle } from "../../contract/ai-preferences";
import type { Client, State } from "../../contract/api";
import { meetingChange, type MeetingAction, type MeetingChange, type SelectedMeeting } from "../../contract/meeting-selection";
import { SummaryStyleSelect } from "../GenerationOptions";
import { requestError, translate } from "../language";
import { ReviewRows } from "./ReviewRows";
import type { Review } from "./SelectionBar";

type Props = {
  api: Pick<Client, "reviewMeetings" | "organizeMeetings" | "summarizeMany">;
  state: Pick<State, "projects" | "job" | "generation" | "batch">;
  review: Review;
  openAISettings: () => void;
  close: () => void;
  done: (message: string) => void;
};

const modes = [
  ["projects", "プロジェクト", FolderInput], ["favorites", "お気に入り", Star],
  ["summary", "要約", Sparkles], ["trash", "ゴミ箱", Trash2],
] as const;
const projectActions = {add:"プロジェクトに追加", move:"このプロジェクトだけに移動", remove:"プロジェクトから外す", clear:"すべてのプロジェクトから外す"} as const;
type ProjectAction = keyof typeof projectActions;

export function MeetingReview({api, state, review, openAISettings, close, done}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [mode,setMode] = useState(review.mode);
  const [expected,setExpected] = useState<SelectedMeeting[]>();
  const [error,setError] = useState("");
  const [busy,setBusy] = useState(false);
  const [operation,setOperation] = useState<ProjectAction>("add");
  const [destination,setDestination] = useState("");
  const [favorite,setFavorite] = useState(true);
  const [style,setStyle] = useState<SummaryStyle | "">("");
  const {projects,job,generation,batch} = state;
  const {ids} = review;
  const restoring = review.mode === "restore";
  useEffect(() => {
    const element = dialog.current!;
    element.showModal();
    let cancelled = false;
    api.reviewMeetings({ids}).then(rows => {
      if (cancelled) return;
      if (rows.some(row => row.trashed !== restoring)) throw new Error("選択した会議が変更されました。内容を確認し直してください。");
      setExpected(rows);
      setFavorite(!rows.every(row => row.favorite));
    }).catch(reason => { if (!cancelled) setError(requestError(reason)); });
    return () => { cancelled = true; element.close(); };
  }, [api,ids,restoring]);

  function selectedAction(): MeetingAction | undefined {
    if (mode === "summary") return;
    if (mode === "favorites") return {kind:favorite ? "favorite" : "unfavorite"};
    if (mode !== "projects") return {kind:mode};
    if (operation === "clear") return {kind:"clear"};
    const project = projects.find(item => item.id === destination);
    if (project) return {kind:operation, project:{id:project.id, name:project.name}};
  }
  const action = selectedAction();
  const edits = new Map<string,MeetingChange>();
  if (expected && action) for (const row of expected) {
    const edit = meetingChange(row,action);
    if (edit) edits.set(row.id,edit);
  }
  const count = edits.size;
  const blocked = mode === "trash" && job && ids.includes(job.meeting);
  const summary = mode === "summary";
  const label = summary ? translate("{0}件を要約", ids.length) : restoring ? translate("{0}件を戻す",count) :
    mode === "trash" ? translate("{0}件をゴミ箱に移動",count) : translate("{0}件を変更",count);

  async function apply() {
    if (busy || !expected || error) return;
    setBusy(true);
    try {
      if (summary) {
        await api.summarizeMany({ids, detail:style || undefined, summaryImages:generation.summaryImages});
        done(translate("{0}件の要約を開始しました", ids.length));
      } else if (action && count) {
        await api.organizeMeetings({expected,action});
        done(translate("{0}件の会議を更新しました",count));
      }
    } catch (reason) { setError(requestError(reason)); }
    finally { setBusy(false); }
  }

  return <dialog className="settings meeting-review" aria-labelledby="meeting-review-title" ref={dialog}
    onCancel={event => { event.preventDefault(); if (!busy) close(); }} onClick={event => {
      if (event.target !== event.currentTarget || busy) return;
      const bounds = event.currentTarget.getBoundingClientRect();
      if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) close();
    }}>
    <h2 id="meeting-review-title">{restoring ? translate("ゴミ箱から戻す") : translate("会議の操作")}<span>{translate("{0} 件を選択中",ids.length)}</span></h2>
    {!restoring && <div role="group" className="review-modes" aria-label={translate("会議の操作")}>
      {modes.map(([key,text,Icon]) => <button key={key} aria-pressed={mode===key} disabled={busy} onClick={() => setMode(key)}><Icon/>{translate(text)}</button>)}
    </div>}
    {mode === "projects" && (projects.length ? <div className="review-fields">
      <select aria-label={translate("所属の変更方法")} disabled={busy} value={operation} onChange={event => setOperation(event.target.value as ProjectAction)}>
        {Object.entries(projectActions).map(([key,text]) => <option value={key} key={key}>{translate(text)}</option>)}
      </select>
      {operation !== "clear" && <select disabled={busy} aria-label={translate("プロジェクト")} value={destination} onChange={event => setDestination(event.target.value)}>
        <option value="">{translate("プロジェクトを選択…")}</option>
        {projects.map(item => <option key={item.id} value={item.id}>{item.name}</option>)}
      </select>}
    </div> : <p>{translate("「プロジェクト」でプロジェクトを作成すると、会議をまとめて整理できます。")}</p>)}
    {mode === "favorites" && <div className="review-fields">
      <select disabled={busy} aria-label={translate("お気に入り")} value={favorite ? "add" : "remove"} onChange={event => setFavorite(event.target.value === "add")}>
        <option value="add">{translate("お気に入りに追加")}</option><option value="remove">{translate("お気に入りから外す")}</option>
      </select>
    </div>}
    {summary && (batch ? <p>{translate("前の一括要約の結果を確認してください。")}</p> : generation.summaryConfigured ? <>
      <div className="review-fields"><SummaryStyleSelect value={style} change={setStyle} defaultStyle={generation.summaryStyle}/></div>
      <p>{translate("{0}件の保存済みの会議内容（メモ・発話・参加者・画像の説明）を設定したモデルに送信し、要約を新しい版として保存しますか？",ids.length)}</p>
      {generation.summaryImages && <p className="review-images">{translate("各会議で説明のない表示中の画像も、最大8枚ずつ画像認識モデルに送ります。")}</p>}
    </> : <button onClick={() => {close(); openAISettings();}}>{translate("AI を設定")}</button>)}
    {mode === "trash" && <p>{translate("ゴミ箱から会議を戻せます。待機中の画像解析やタスクは取り消され、復元しても再開しません。")}</p>}
    {expected ? <ReviewRows meetings={expected} projects={projects} edits={edits} showProjects={mode === "projects"} preview={!!action}/>
      : !error && <p role="status">{translate("読み込み中…")}</p>}
    {blocked && <p role="alert">{translate("録音または文字起こしが完了してから操作してください。")}</p>}
    {error && <p role="alert">{error}</p>}
    <div className="review-buttons">
      <button autoFocus disabled={busy} onClick={close}>{translate("キャンセル")}</button>
      <button className={mode === "trash" ? "destructive" : "commit"} disabled={busy || !expected || !!blocked || !!error ||
        (summary ? !!batch || !generation.summaryConfigured : !count)} onClick={apply}>{busy ? translate("処理中…") : label}</button>
    </div>
  </dialog>;
}
