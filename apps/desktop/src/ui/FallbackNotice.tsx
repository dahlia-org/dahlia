import type { GenerationKind } from "../contract/generation-models";
import { translate } from "./language";

export function FallbackNotice({kind}:{kind:GenerationKind}) {
  return <small>{kind==="image" ? translate("通常モデルで解析できない場合、各試行で同じ画像を代替モデルにも一度送ります。ライブ Canvas には使いません。") :
    translate("要約できない場合に、同じ会議内容を代替モデルに一度だけ送ります。自動・一括要約にも適用します。")}</small>;
}
