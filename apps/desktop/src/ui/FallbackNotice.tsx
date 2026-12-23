import { translate } from "./language";

export function FallbackNotice() {
  return <small>{translate("要約できない場合に、同じ会議内容を代替モデルに一度だけ送ります。自動・一括要約にも適用します。")}</small>;
}
