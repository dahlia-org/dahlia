import { AudioLines, Mic, Play, Square, Volume2 } from "@lucide/solid";
import { createEffect, createSignal, For, Show } from "solid-js";
import type { AudioTransition, DiagnosticRequests, UsageSnapshot } from "../../contract/diagnostics";
import type { RequestClient } from "../../contract/request";
import { createTranslator } from "../language";
import { localTimestamp } from "./diagnostic-entries";

export function AudioUsageView({api}: {api: RequestClient<DiagnosticRequests>}) {
  const translate=createTranslator();
  function appName(app: string) { return app === "other" ? translate("その他のアプリ") : app; }

  function action({direction, active, initial}: AudioTransition) {
    if (direction === "input") return translate(initial ? "入力を確認" : active ? "入力を開始" : "入力を停止");
    return translate(initial ? "出力を確認" : active ? "出力を開始" : "出力を停止");
  }
  const [running, setRunning] = createSignal(false);
  const [usage, show] = createSignal<UsageSnapshot>();
  const [failed, report] = createSignal(false);

  createEffect(running,enabled => {
    if (!enabled) return;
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
  });

  return <div class="audio-usage">
    <p>{translate("会議アプリの音声入出力を確認します。音声は録音せず、停止時や画面を離れたときに履歴を破棄します。")}</p>
    <button type="button" class="usage-toggle" data-running={String(running())} onClick={()=>{
      report(false);
      show(undefined);
      setRunning(!running());
    }}>{running() ? <><Square/>{translate("確認を停止")}</> : <><Play/>{translate("確認を開始")}</>}</button>
    <Show when={!failed()} fallback={<p role="alert">{translate("音声の使用状況を取得できませんでした。もう一度開始してください。")}</p>}>
      <Show when={running() && usage()?.current} fallback={<div class="usage-empty"><AudioLines/>
        <p>{running() ? translate("確認中…") : translate("使用中のアプリを表示するには、確認を開始してください。")}</p></div>}>{current=><>
        <dl class="usage-now">
          {(["input","output"] as const).map(direction=><div data-direction={direction}>
            <dt>{direction==="input" ? <><Mic/>{translate("音声入力")}</> : <><Volume2/>{translate("音声出力")}</>}</dt>
            <dd><For each={current()[direction]} fallback={translate("使用なし")}>{name=><span>{appName(name)}</span>}</For></dd>
          </div>)}
        </dl>
        <h3>{translate("直近の変化")}</h3>
        <div class="diagnostic-list" role="region" tabindex={0} aria-label={translate("直近の変化")}>
          <For each={usage()?.changes.slice().reverse()} fallback={<p>{translate("使用状況が変わると、ここに表示されます。")}</p>}>
            {event=><div class="diagnostic-entry">
              <time>{localTimestamp(event.at).slice(11)}</time><span>{appName(event.app)}</span><small>{action(event)}</small>
            </div>}
          </For>
        </div>
      </>}</Show>
    </Show>
  </div>;
}
