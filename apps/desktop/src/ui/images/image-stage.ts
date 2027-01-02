import type { ImageProgress } from "../../contract/media";
import type { translate } from "../language-core";

export function stageLabel({stage,status,attempts}:ImageProgress,t:typeof translate) {
  const device=stage==="device";
  switch (status) {
    case "waiting": return t("画像認識モデルに接続できません");
    case "interrupted": return t("AI 解析を中断しました");
    case "failed": return t(device ? "Mac で文字を認識できませんでした" : "AI で解析できませんでした");
    case "running": return t(device ? "Mac で文字を認識中" : "AI で画像を解析中");
    case "queued": return attempts ? t("自動再試行待ち · {0}/5",attempts+1) : t(device ? "Mac での認識待ち" : "AI 解析待ち");
  }
}
