import { createEffect, createMemo, createSignal, For, Show } from "solid-js";
import { ArrowUpRight, CalendarDays, Camera, CheckCircle2, CircleAlert, CircleHelp, LockKeyhole, Mic, RefreshCw, Volume2 } from "@lucide/solid";
import type { DeviceRequests, Permission, PermissionStatus, RequestablePermission } from "../../contract/media";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { RequestClient } from "../../contract/request";
import { createTranslator } from "../language";
import type { Message } from "../language-core";
import { latestRequest } from "../workspace-changes";
import { MicrophoneTest } from "./MicrophoneTest";

const permissions = {
  microphone: {icon: Mic, title: "マイク", detail: "自分の声や、同じ部屋の人の声を録音します。"},
  systemAudio: {icon: Volume2, title: "Mac の音声", detail: "通話相手の声を録音します。「システムオーディオの録音のみ」で許可できます。"},
  screen: {icon: Camera, title: "画面収録（撮影）", detail: "撮影とブラウザの通話終了検知に使います。音声の録音には不要です。"},
  calendar: {icon: CalendarDays, title: "カレンダーの読み取り", detail: "Mac の予定を表示します。Google カレンダーだけを使う場合は不要です。"},
} as const;

const states = {
  granted: [CheckCircle2, "許可済み"], denied: [CircleAlert, "未許可"], restricted: [LockKeyhole, "制限あり"],
  notDetermined: [CircleHelp, "未確認"], requiresReview: [CircleHelp, "要確認"],
} as const;

type Props={
  api:RequestClient<Pick<DeviceRequests,"permissions"|"requestPermission">> & Parameters<typeof MicrophoneTest>[0]["api"];
  settings:RecordingPreferences;blocked:boolean;
};

export function Permissions(props:Props) {
  const t=createTranslator();
  const {api}=props;
  const [access,show]=createSignal<PermissionStatus>();
  const [busy,lock]=createSignal<Permission|"check">();
  const [error,fail]=createSignal<Message>();
  const read=latestRequest();
  let prompting=false;
  function check(pane?:RequestablePermission) {
    if (prompting) return;
    prompting=!!pane;
    lock(pane ?? "check");fail(undefined);
    void read.run(()=>pane ? api.requestPermission({pane}) : api.permissions({}),result=>{
      prompting=false;show(result);lock(undefined);
    },()=>{
      prompting=false;show(undefined);fail("権限を確認できませんでした。");lock(undefined);
    });
  }
  createEffect(()=>true,()=>{
    const refresh=()=>check();
    refresh();
    window.addEventListener("focus",refresh);
    return ()=>{read.cancel();window.removeEventListener("focus",refresh);};
  });
  function open(pane:Permission) {
    fail(undefined);
    void api.openPrivacy({pane}).catch(()=>fail("システム設定を開けませんでした。"));
  }
  const required=createMemo<Permission[]>(()=>props.settings.source==="mic" ? ["microphone"] :
    props.settings.source==="system" ? ["systemAudio"] : ["microphone","systemAudio"]);
  const optional=()=>(Object.keys(permissions) as Permission[]).filter(pane=>!required().includes(pane));

  function row(pane:Permission) {
    const {icon:Icon,title,detail}=permissions[pane];
    const status=()=>access()?.[pane];
    const prompt=()=>status()==="notDetermined" && (pane==="microphone" || pane==="calendar") ? pane : undefined;
    return <div class="permission-row" data-permission={pane}>
      <Icon aria-hidden="true"/>
      <div>
        <div class="permission-title"><strong>{t(title)}</strong>
          <Show when={status() ?? "requiresReview"} keyed>{value=>{
            const [Status,label]=states[value];
            return <span data-state={status()}><Status/>{!status() && busy() ? t("確認中…") : t(label)}</span>;
          }}</Show>
        </div>
        <small>{t(detail)}</small>
        {status()==="restricted" && <small>{t("この Mac の管理者にお問い合わせください。")}</small>}
      </div>
      <Show when={prompt()} keyed fallback={<button type="button" onClick={()=>open(pane)} aria-label={t("{0}の設定を開く",t(title))}>
        {t("設定を開く")}<ArrowUpRight/>
      </button>}>{request=>
        <button type="button" disabled={!!busy()} onClick={()=>check(request)} aria-label={t("{0}の許可を求める",t(title))}>
          {t(busy()===pane ? "確認中…" : "許可を求める")}
        </button>}
      </Show>
    </div>;
  }
  return <div class="details access-guide" data-setting="general.permissions" aria-busy={busy() ? "true":"false"}>
    <div class="access-heading"><h2>{t("Mac のアクセス権")}</h2>
      <button type="button" disabled={!!busy()} onClick={()=>check()}><RefreshCw/>{t("再確認")}</button>
    </div>
    <Show when={error()}>{message=><p role="alert">{t(message())}</p>}</Show>
    <MicrophoneTest api={api} settings={props.settings} blocked={props.blocked}/>
    <div aria-live="polite">
      <h3>{t("選択した録音元に必要")}</h3>
      <div class="permission-group" data-required="true"><For each={required()}>{row}</For></div>
      <h3>{t("その他の機能")}</h3>
      <div class="permission-group"><For each={optional()}>{row}</For></div>
    </div>
    <small>{t("システム設定から戻ると自動で再確認します。変更が反映されない場合は、録音を停止してから Dahlia を再起動してください。")}</small>
  </div>;
}
