import type { Agent } from "../contract/assistant";
import { translate } from "./language";

export function memoryStatus(agent:Agent,hasModel:boolean) {
  if (agent.paused) return translate("自動実行が停止中のため、メモリーの整理も停止しています。");
  if (!hasModel) return translate("自動実行のモデルを選ぶとメモリーを整理できます。");
  return translate("毎日、指定時刻以降の待機中に、この Agent の自動実行モデルで新しい対話とメモリーを整理します。参照・添付・会議検索を使った会話とタスクは除きます。");
}
