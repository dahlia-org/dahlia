import { ShieldCheck, ShieldQuestion, TriangleAlert } from "lucide-react";

export const approvalOptions={
  ask:{Icon:ShieldQuestion,title:"常に確認",description:"操作のたびに内容を確認し、今回だけ許可するか拒否します。"},
  autoReview:{Icon:ShieldCheck,title:"AI 審査",description:"履歴と操作内容を審査モデルに追加送信します。否認された操作は実行せず、審査できないときだけ手動で確認します。"},
  fullAccess:{Icon:TriangleAlert,title:"確認をスキップ",description:"確認も AI 審査もせずに実行します。外部への送信や削除も含みます。「常に確認」で戻せます。"},
} as const;
