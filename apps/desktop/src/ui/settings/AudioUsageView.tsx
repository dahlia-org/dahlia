import { AudioLines, Mic, Play, Square, Volume2 } from "lucide-react";
import { useEffect, useState } from "react";
import type { AudioTransition, DiagnosticRequests, UsageSnapshot } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";
import { translate } from "../language";
import { localTimestamp } from "./diagnostic-entries";

function appName(app: string) { return app === "other" ? translate("その他のアプリ") : app; }

function action({direction, active, initial}: AudioTransition) {
  if (direction === "input") return translate(initial ? "入力を確認" : active ? "入力を開始" : "入力を停止");
  return translate(initial ? "出力を確認" : active ? "出力を開始" : "出力を停止");
}

export function AudioUsageView({api}: {api: RequestClient<DiagnosticRequests>}) {
  const [running, setRunning] = useState(false);
  const [usage, show] = useState<UsageSnapshot>();
  const [failed, report] = useState(false);

  useEffect(() => {
    if (!running) return;
    const id = crypto.randomUUID();
    let closed = false;
    let timer: number | undefined;
    const started = api.startAudioUsage({id});
    function stop() {
      if (closed) return;
      closed = true;
      window.clearTimeout(timer);
      void started.then(() => api.stopAudioUsage({id})).catch(() => {});
    }
    function finish(error: boolean) {
      if (closed) return;
      stop();
      report(error);
      show(undefined);
      setRunning(false);
    }
    async function read() {
      if (closed) return;
      try {
        const result = await api.audioUsage({id});
        if (closed) return;
        if (!result) return finish(true);
        show(result);
        timer = window.setTimeout(read, result.current ? 1000 : 200);
      } catch { finish(true); }
    }
    void started.then(read, () => finish(true));
    const leave = () => finish(false);
    window.addEventListener("pagehide", leave);
    return () => { window.removeEventListener("pagehide", leave); stop(); };
  }, [running, api]);

  return <div className="audio-usage">
    <p>{translate("会議アプリの音声入出力を確認します。音声は録音せず、停止時や画面を離れたときに履歴を破棄します。")}</p>
    <button type="button" className="usage-toggle" data-running={running} onClick={() => {
      report(false);
      show(undefined);
      setRunning(!running);
    }}>{running ? <><Square/>{translate("確認を停止")}</> : <><Play/>{translate("確認を開始")}</>}</button>
    {failed ? <p role="alert">{translate("音声の使用状況を取得できませんでした。もう一度開始してください。")}</p>
      : !running || !usage?.current ? <div className="usage-empty"><AudioLines/>
        <p>{running ? translate("確認中…") : translate("使用中のアプリを表示するには、確認を開始してください。")}</p></div>
      : <>
        <dl className="usage-now">
          {(["input", "output"] as const).map(direction => {
            const names = usage.current![direction];
            return <div key={direction} data-direction={direction}>
              <dt>{direction === "input" ? <><Mic/>{translate("音声入力")}</> : <><Volume2/>{translate("音声出力")}</>}</dt>
              <dd>{names.length ? names.map(name => <span key={name}>{appName(name)}</span>) : translate("使用なし")}</dd>
            </div>;
          })}
        </dl>
        <h3>{translate("直近の変化")}</h3>
        <div className="diagnostic-list" role="region" tabIndex={0} aria-label={translate("直近の変化")}>
          {!usage.changes.length && <p>{translate("使用状況が変わると、ここに表示されます。")}</p>}
          {usage.changes.slice().reverse().map((event, index) => <div className="diagnostic-entry" key={index}>
            <time>{localTimestamp(event.at).slice(11)}</time><span>{appName(event.app)}</span><small>{action(event)}</small>
          </div>)}
        </div>
      </>}
  </div>;
}
