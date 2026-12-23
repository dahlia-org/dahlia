import { useEffect, useId, useRef, useState } from "react";
import { AppWindow, Camera, ChevronRight, Monitor, RefreshCw, Search } from "lucide-react";
import type { PanelClient } from "../contract/api";
import type { CaptureWindow, RecordingJob } from "../contract/media";
import { requestError, translate } from "./language";

type Props = {
  api: Pick<PanelClient, "captureWindows" | "startAutomatic" | "stopAutomatic">;
  job: RecordingJob;
  act: (request: Promise<void>) => void;
  inline?: boolean;
};

function windowKey(window: CaptureWindow) {
  return `${window.pid}:${window.id}`;
}

function CapturePicker({api, job, act, inline, close}: Props & {close: () => void}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const description = useId();
  const [revision, refresh] = useState(0);
  const [windows, setWindows] = useState<CaptureWindow[]>();
  const [error, setError] = useState("");
  const [selection, select] = useState("");
  const {recording} = job;

  useEffect(() => {
    dialog.current?.showModal();
  }, []);

  useEffect(() => {
    let closed = false;
    void api.captureWindows({recording}).then(items => {
      if (!closed) setWindows(items);
    }, reason => {
      if (!closed) setError(requestError(reason));
    });
    return () => { closed = true; };
  }, [api, recording, revision]);

  function reload() {
    select("");
    setError("");
    setWindows(undefined);
    refresh(current => current + 1);
  }

  const window = windows?.find(item => windowKey(item) === selection);
  const target = selection === "display" ? "display" : window && {id: window.id, pid: window.pid};
  function start() {
    if (!target) return;
    close();
    act(api.startAutomatic({recording, target}));
  }

  const picker = <div className="details capture-picker">
    <div className="capture-heading">
      <strong>{translate("今回の録音で撮影する対象")}</strong>
      <button disabled={!windows && !error} aria-label={translate("一覧を更新")} onClick={reload}><RefreshCw/></button>
    </div>
    <select autoFocus aria-label={translate("撮影対象を選択")} value={selection} aria-describedby={description} onChange={event => select(event.target.value)}>
      <option disabled value="">{!windows && !error ? translate("ウィンドウを確認中…") : translate("撮影対象を選択")}</option>
      {windows?.map(item => <option key={windowKey(item)} value={windowKey(item)}>{item.name}</option>)}
      <option value="display">{translate("主画面全体")}</option>
    </select>
    {error && <span role="alert">{error}</span>}
    <small id={description}>{selection === "display" ? translate("通知やほかのアプリを含む主画面全体が保存されます。") :
      translate("選んだウィンドウを閉じても、主画面全体の撮影には切り替わりません。")}
      {job.canvasThread && <strong>{translate("新しい画像はライブ Canvas にも送信されます。")}</strong>}
      {job.analyzeCaptures && <strong>{translate("撮影画像を AI に送信")}</strong>}
    </small>
    <div className="actions"><button onClick={close}>{translate("キャンセル")}</button>
      <button className="start-capture" disabled={!target} onClick={start}>{translate("自動撮影を開始")}</button></div>
  </div>;
  const label = translate("今回の撮影対象");
  if (inline) return <div role="group" className="panel-picker" aria-label={label} onKeyDown={event => {
    if (event.key === "Escape" && !event.nativeEvent.isComposing) close();
  }}>{picker}</div>;
  return <dialog className="settings capture-dialog" ref={dialog} aria-label={label} onCancel={close}>{picker}</dialog>;
}

function ChooseCapture(props: Props) {
  const [open, setOpen] = useState(false);
  const trigger = useRef<HTMLButtonElement>(null);
  function close() {
    setOpen(false);
    requestAnimationFrame(() => trigger.current?.focus());
  }
  return <>
    <button className="capture-target" ref={trigger} onClick={() => setOpen(true)} aria-expanded={open} aria-haspopup={props.inline ? undefined : "dialog"}>
      <Camera/>{translate("自動スクリーンショット")}{!props.inline && <ChevronRight/>}
    </button>
    {open && <CapturePicker {...props} close={close}/>}
  </>;
}

export function CaptureTarget(props: Props) {
  const {api, job: {recording, automatic}, act} = props;
  if (!automatic) return <ChooseCapture key={recording} {...props}/>;
  const stop = () => act(api.stopAutomatic({recording, capture: automatic.id}));
  if (automatic.target === "selecting") return <button className="capture-target selecting"
    aria-description={translate("会議ウィンドウを探しています。中止しても録音は続きます。")} onClick={stop}>
    <Search/>{translate("窓の自動選択を中止")}
  </button>;
  const display = automatic.target === "display";
  return <button className="capture-target capturing" aria-description={translate("自動撮影を停止")} onClick={stop}>
    {display ? <Monitor/> : <AppWindow/>}{display ? translate("主画面の撮影を停止") : translate("ウィンドウ撮影を停止")}
  </button>;
}
