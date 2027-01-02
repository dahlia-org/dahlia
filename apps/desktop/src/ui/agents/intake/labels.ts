import { settingPages } from "../../../contract/setting-navigation";
import type { ServiceRegistration } from "../../../contract/gateway";
import { isDahliaConnector, type IntakeResult, type IntakeRun, type IntakeSource } from "../../../contract/intake";
import { language, translate, type Message } from "../../language-core";

const results={running:"取り込み中…",success:"取り込み完了",limit:"上限に到達",incomplete:"取得が未完了",failed:"取り込み失敗",
  stopped:"取り込みを中断",disconnected:"接続解除済み"} as const satisfies Record<IntakeResult,Message>;

export function resultLabel(run:IntakeRun) {
  const status=translate(results[run.status]);
  if (!run.added && !run.observed && run.status!=="success") return status;
  return `${status} · ${translate("確認 {0} 件、追加 {1} 件",run.observed,run.added)}`;
}

export function runTime(time:number) {
  return new Date(time).toLocaleString(language(),{dateStyle:"medium",timeStyle:"short"});
}

export function frequency(minutes:number) {
  if (minutes===1440) return translate("毎日");
  if (minutes===60) return translate("1時間ごと");
  return minutes%60 ? translate("{0}分ごと",minutes) : translate("{0}時間ごと",minutes/60);
}

export function connectionLabel(connection:ServiceRegistration) {
  const direct=isDahliaConnector(connection);
  const page=direct ? settingPages.connections : settingPages.connectors;
  return [connection.displayName ?? connection.service,page[language()],direct ? connection.origin : connection.host].filter(Boolean).join(" · ");
}

export function bindingReason(source:IntakeSource) {
  if (source.binding?.state==="retired") return translate("接続変更前の履歴です。ここでの編集は現在の取り込み元に反映されません。");
  if (source.binding?.state==="unbound") return translate("接続が未割り当てです。再割り当て時にこの条件を引き継ぎます。");
}
