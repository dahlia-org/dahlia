import { useEffect, useState } from "react";
import { CheckCircle2, CircleAlert, RefreshCw } from "lucide-react";
import type { CaptionLanguages, CaptionLanguageStatus } from "../../contract/media";
import { speechLanguage } from "../../contract/recognition";
import { language, translate } from "../language";

type Props = CaptionLanguages & {refresh:()=>void; inspect: (input:CaptionLanguages)=>Promise<CaptionLanguageStatus>};

function guidance(status:CaptionLanguageStatus | null | undefined, matching:boolean) {
  if (status === undefined) return translate("この Mac の言語を確認中…");
  if (!status) return translate("言語の状態を確認できませんでした。");
  if (status.speech === "unsupported") return translate("この Mac では別の認識言語を選んでください。");
  if (status.speech === "missing") return translate("音声認識の言語が未インストールです。この言語で文字起こしを行うとダウンロードされます。");
  if (matching) return translate("認識言語と翻訳先が同じため、原文だけを表示します。");
  if (status.translation === "unsupported") return translate("この組み合わせでは翻訳できません。別の翻訳先を選んでください。");
  if (status.translation === "missing") return translate("原文のみ表示できます。Mac のシステム設定で翻訳言語をダウンロードしてください。");
  return translate("この Mac で利用できます。");
}

export function CaptionReadiness({inspect,locale,target,refresh}:Props) {
  const [status,setStatus] = useState<CaptionLanguageStatus | null>();
  const sourceCode = locale.split("-")[0]!;
  const targetCode = target?.split("-")[0];
  const matching = sourceCode === targetCode;
  const names = new Intl.DisplayNames(language(),{type:"language"});
  const ready = status?.speech === "installed" && (!target || status.translation === "installed");
  useEffect(()=>{
    let active = true;
    const timer = setTimeout(()=>{
      void inspect({locale,target}).then(result=>{if (active) setStatus(result);},()=>{if (active) setStatus(null);});
    },200);
    return ()=>{active=false;clearTimeout(timer);};
  },[inspect,locale,target]);

  return <div className="caption-readiness" aria-busy={status===undefined}>
    <div aria-live="polite">
      <strong>{status!==undefined && (ready ? <CheckCircle2 aria-hidden/> : <CircleAlert aria-hidden/>)}
        {names.of(speechLanguage(locale))}{targetCode && !matching && ` → ${names.of(targetCode)}`}
      </strong>
      <small>{guidance(status,matching)}</small>
    </div>
    <button className="quiet" type="button" disabled={status===undefined} onClick={refresh}>
      <RefreshCw aria-hidden/>{translate("再確認")}
    </button>
  </div>;
}
