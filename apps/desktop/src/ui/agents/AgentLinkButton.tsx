import { Check, Link2, RefreshCw } from "lucide-react";
import { translate } from "../language";
import { useCopyFeedback } from "../useCopyFeedback";

export function AgentLinkButton({write,chat=false}:{write:()=>Promise<void>;chat?:boolean}) {
  const {copy,feedback,status}=useCopyFeedback(write);
  const label=chat ? translate("現行チャットのリンクをコピー") : translate("文書のリンクをコピー");
  const Icon=status==="copied" ? Check : status==="failed" ? RefreshCw : Link2;
  return <button type="button" className="agent-link electrobun-webkit-app-region-no-drag" data-status={status}
    aria-description={feedback || label} aria-label={label} aria-disabled={status==="writing"} onClick={copy}>
    <Icon aria-hidden/><span role="status">{feedback || (chat ? label : "")}</span>
  </button>;
}
