import { useId, useRef } from "react";
import { Info, TriangleAlert } from "lucide-react";
import type { State } from "../../contract/api";
import type { SummarySource } from "../../contract/library";
import { harnessName, type ModelChoice } from "../../contract/provider";
import type { SummaryImageCoverage } from "../../contract/summary-images";
import { summaryStyles } from "../../contract/ai-preferences";
import { HarnessIcon } from "../HarnessTabs";
import { translate } from "../language";
import { intensity } from "../reasoning";
import { positionSummaryPopover } from "./popover";

function modelDetails(choice:ModelChoice, requested=false) {
  const effort=choice.thinking ? translate(intensity[choice.thinking]) : requested ? translate("自動") : undefined;
  return <span className="summary-origin-model" aria-description={choice.provider}>
    <HarnessIcon name={harnessName(choice)}/><bdi>{choice.provider.startsWith("Dahlia / ") && `${choice.provider} / `}{choice.model}</bdi>
    {effort && <small aria-label={`${translate("推論強度")} · ${effort}`}>{effort}</small>}
  </span>;
}

function imageDetails({total,described,failed,timedOut}:SummaryImageCoverage) {
  const skipped=total-described-failed-timedOut;
  return [described && translate("説明を使用：{0} 枚",described), skipped && translate("資料なし：{0} 枚",skipped),
    failed && translate("解析失敗：{0} 枚",failed), timedOut && translate("時間切れ：{0} 枚",timedOut)].filter(Boolean).join(" · ");
}

export function SummaryOrigin({source,recordings}:{source?:SummarySource;recordings:State["recordings"]}) {
  const panelId=useId();
  const trigger=useRef<HTMLButtonElement>(null);
  if (!source) return <span className="summary-unknown">{translate("生成情報不明")}</span>;
  const versions=new Set(source.revisions);
  const latest=recordings.flatMap(({revisions})=>revisions[0] ? [revisions[0].id] : []);
  const changed=latest.length!==versions.size || latest.some(revision=>!versions.has(revision));
  const missed=source.images && source.images.failed+source.images.timedOut;
  return <>
    <button className="summary-model" ref={trigger} popoverTarget={panelId} aria-description={translate("生成情報")}>
      <HarnessIcon name={harnessName(source)}/><span>{source.model}</span>{source.thinking && <small>{translate(intensity[source.thinking])}</small>}<Info aria-hidden/>
    </button>
    <div className="summary-origin" id={panelId} popover="auto" role="group" aria-label={translate("生成情報")}
      onToggle={event=>{if (event.newState==="open" && trigger.current) positionSummaryPopover(event.currentTarget,trigger.current);}}>
      <h3>{translate("生成情報")}</h3>
      <dl>
        <dt>{translate("要求モデル")}</dt><dd>{source.requested ? modelDetails(source.requested,true) : translate("記録なし")}</dd>
        <dt>{translate("実行モデル")}</dt><dd>{modelDetails(source)}</dd>
        <dt>{translate("要約スタイル")}</dt><dd>{translate(summaryStyles[source.detail])}</dd>
        {source.images && <><dt>{translate("画像の解析")}</dt><dd>{imageDetails(source.images)}</dd></>}
      </dl>
    </div>
    {(changed || !!missed) && <div role="status" className="summary-warning"><TriangleAlert aria-hidden/>
      {changed && <span>{translate("現在の文字起こしと異なります")}</span>}
      {!!missed && <span>{translate("{0} 枚を解析できませんでした",missed)}</span>}
    </div>}
  </>;
}
