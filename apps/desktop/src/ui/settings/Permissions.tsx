import { useEffect, useRef, useState, type ReactNode } from "react";
import { ArrowUpRight, CalendarDays, Camera, CheckCircle2, CircleAlert, CircleHelp, LockKeyhole, Mic, RefreshCw, Volume2 } from "lucide-react";
import type { DeviceRequests, Permission, PermissionStatus, RequestablePermission } from "../../contract/media";
import type { RecordingPreferences } from "../../contract/recording-preferences";
import type { RequestClient } from "../../contract/request";
import { translate, type Message } from "../language";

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

type Props = {
  api: RequestClient<Pick<DeviceRequests, "permissions" | "openPrivacy" | "requestPermission">>;
  source: RecordingPreferences["source"];
  microphoneTest:ReactNode;
};

function useDevicePermissions(api: Props["api"]) {
  const [access, setAccess] = useState<PermissionStatus>();
  const [busy, setBusy] = useState<Permission | "check">();
  const [error, setError] = useState<Message>();
  const revision = useRef(0);
  const prompting = useRef(false);

  async function check(pane?: RequestablePermission) {
    if (prompting.current) return;
    prompting.current = !!pane;
    const request = ++revision.current;
    setBusy(pane ?? "check");
    setError(undefined);
    try {
      const result = await (pane ? api.requestPermission({pane}) : api.permissions({}));
      if (request === revision.current) setAccess(result);
    } catch {
      if (request === revision.current) {
        setAccess(undefined);
        setError("権限を確認できませんでした。");
      }
    } finally {
      if (request === revision.current) { prompting.current = false; setBusy(undefined); }
    }
  }

  useEffect(() => {
    const refresh = () => void check();
    refresh();
    window.addEventListener("focus", refresh);
    return () => { revision.current++; prompting.current = false; window.removeEventListener("focus", refresh); };
  }, [api]);

  function open(pane: Permission) {
    setError(undefined);
    void api.openPrivacy({pane}).catch(() => setError("システム設定を開けませんでした。"));
  }

  return {access, busy, error, check, open};
}

export function Permissions({api, source, microphoneTest}: Props) {
  const {access, busy, error, check, open} = useDevicePermissions(api);
  const required: Permission[] = source === "mic" ? ["microphone"] : source === "system" ? ["systemAudio"] : ["microphone", "systemAudio"];
  const optional = (Object.keys(permissions) as Permission[]).filter(pane => !required.includes(pane));

  function row(pane: Permission) {
    const {icon: Icon, title, detail} = permissions[pane];
    const status = access?.[pane];
    const [Status, label] = states[status ?? "requiresReview"];
    const prompt = status === "notDetermined" && (pane === "microphone" || pane === "calendar") ? pane : undefined;
    return <div className="permission-row" data-permission={pane} key={pane}>
      <Icon aria-hidden="true"/>
      <div>
        <div className="permission-title"><strong>{translate(title)}</strong>
          <span data-state={status}><Status/>{!status && busy ? translate("確認中…") : translate(label)}</span>
        </div>
        <small>{translate(detail)}</small>
        {status === "restricted" && <small>{translate("この Mac の管理者にお問い合わせください。")}</small>}
      </div>
      {prompt ? <button type="button" disabled={!!busy} onClick={() => void check(prompt)} aria-label={translate("{0}の許可を求める", translate(title))}>
        {busy === pane ? translate("確認中…") : translate("許可を求める")}
      </button> : <button type="button" onClick={() => open(pane)} aria-label={translate("{0}の設定を開く", translate(title))}>
        {translate("設定を開く")}<ArrowUpRight/>
      </button>}
    </div>;
  }

  return <div className="details access-guide" data-setting="general.permissions" aria-busy={!!busy}>
    <div className="access-heading"><h2>{translate("Mac のアクセス権")}</h2>
      <button type="button" disabled={!!busy} onClick={() => void check()}><RefreshCw/>{translate("再確認")}</button>
    </div>
    {error && <p role="alert">{translate(error)}</p>}
    {microphoneTest}
    <div aria-live="polite">
      <h3>{translate("選択した録音元に必要")}</h3>
      <div className="permission-group" data-required="true">{required.map(row)}</div>
      <h3>{translate("その他の機能")}</h3>
      <div className="permission-group">{optional.map(row)}</div>
    </div>
    <small>{translate("システム設定から戻ると自動で再確認します。変更が反映されない場合は、録音を停止してから Dahlia を再起動してください。")}</small>
  </div>;
}
