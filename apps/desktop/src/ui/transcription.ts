import { translate } from "./language-core";
import type { TranscriptionFailure } from "../contract/media";

export function failureMessage(failure: TranscriptionFailure) {
  switch (failure.status) {
    case "stalled": return translate("音声解析が{0}分間進まなかったため、文字起こしを停止しました。", failure.stallMinutes);
    case "interrupted": return translate("文字起こしが中断されました。");
    case "cancelled": return translate("文字起こしを中止しました。");
    case "failed": return translate("文字起こしに失敗しました。");
  }
}
