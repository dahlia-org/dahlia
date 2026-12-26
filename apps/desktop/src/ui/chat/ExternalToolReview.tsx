import { Braces, Cable, Globe, Server } from "lucide-react";
import type { ExternalReview, McpPageReview } from "../../contract/tool-review";
import { translate } from "../language";

export function ExternalToolReview({request}:{request:ExternalReview|McpPageReview}) {
  return <div className="external-review">
    <dl>
      {request.kind==="external" ? <div><dt><Cable aria-hidden="true"/>{translate("実行するツール")}</dt><dd><bdi>{request.name}</bdi></dd></div>
        : <div><dt><Globe aria-hidden="true"/>{translate("移動先")}</dt><dd><bdi dir="ltr">{new URL(request.url).host}</bdi></dd></div>}
      <div><dt><Server aria-hidden="true"/>{translate(request.kind==="external" ? "外部の送信先" : "リクエスト元")}</dt>
        <dd><bdi>{request.service}</bdi><bdi>{request.kind==="external" && `${request.owner} / `}{request.host}</bdi></dd>
      </div>
    </dl>
    {request.kind==="external" ? <>
      <div className="argument-label"><Braces aria-hidden="true"/>{translate("引数")}<span>JSON</span></div>
      <pre dir="ltr">{request.arguments}</pre>
    </> : <>
      <pre dir="ltr" className="mcp-address">{request.url}</pre>
      {request.message && <blockquote className="mcp-message">
        <small>{translate("サービスからのメッセージ")}</small><bdi>{request.message}</bdi>
      </blockquote>}
      {request.action==="finished" && <p className="review-disclosure">{translate("完了した場合のみ、同じリクエストをもう一度送ります。")}</p>}
    </>}
  </div>;
}
