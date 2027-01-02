import type { CaptionLanguageStatus } from "../../contract/media";
import { translate } from "../language-core";

export function guidance(status:CaptionLanguageStatus | null | undefined, matching:boolean) {
  if (status === undefined) return translate("この Mac の言語を確認中…");
  if (!status) return translate("言語の状態を確認できませんでした。");
  if (status.speech === "unsupported") return translate("この Mac では別の認識言語を選んでください。");
  if (status.speech === "missing") return translate("音声認識の言語が未インストールです。この言語で文字起こしを行うとダウンロードされます。");
  if (matching) return translate("認識言語と翻訳先が同じため、原文だけを表示します。");
  if (status.translation === "unsupported") return translate("この組み合わせでは翻訳できません。別の翻訳先を選んでください。");
  if (status.translation === "missing") return translate("原文のみ表示できます。Mac のシステム設定で翻訳言語をダウンロードしてください。");
  return translate("この Mac で利用できます。");
}
