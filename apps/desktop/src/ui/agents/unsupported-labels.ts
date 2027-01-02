import type { UnsupportedPart } from "../../contract/agent-packages";
import type { Message } from "../language-core";

export const unsupportedLabels = {
  tool:"MCP ツール", event:"イベントの候補", schedule:"変換できないオートメーション", timezone:"この Mac の時刻で実行するオートメーション",
  results:"引き継がない結果の送り先", memory:"メモ", avatar:"アイコン", file:"ファイル", field:"未対応の項目", missing:"含まれていないファイル",
} as const satisfies Record<UnsupportedPart["part"],Message>;
