import { Workflow } from "lucide-react";
import type { CanvasAPI } from "../../contract/api";
import type { CanvasWindowSource } from "../../contract/canvas-link";
import type { RequestClient } from "../../contract/request";
import { translate, useDisplayLanguage } from "../language";
import { Canvas } from "../Canvas";
import { CanvasLink } from "./CanvasLink";

type Props = {api:RequestClient<CanvasAPI["bun"]["requests"]>; board:CanvasWindowSource};

export function CanvasWindow({api,board}:Props) {
  useDisplayLanguage();
  return <>
    <div className="canvas-window-title">{board.title}</div>
    <CanvasLink compact copy={()=>api.copyCanvasLink({})}/>
    {board.body===null ? <div className="empty canvas-waiting">
      <Workflow aria-hidden/><b>{translate("まだキャンバスがありません")}</b>
      <p>{translate("この会議のキャンバスを作成すると、ここに表示されます。")}</p>
    </div> : <Canvas api={api} source={board.body} standalone/>}
  </>;
}
