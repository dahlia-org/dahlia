import { memo, useState } from "react";
import { Check, Copy, RefreshCw } from "lucide-react";
import { ChatMarkdown } from "../../../../../packages/ui/src/screens/ChatMarkdown";
import type { ChatClient } from "../../contract/chat-window";
import { canvasMeeting } from "../../contract/canvas-link";
import { parseAgentLink } from "../../contract/agent-link";
import { requestError, translate, useDisplayLanguage } from "../language";
import { useCopyFeedback } from "../useCopyFeedback";

type Props = { api: Pick<ChatClient, "copyChatText">; text: string };

export function CopyChatText({ api, text, code = false, label:customLabel }: Props & { code?: boolean; label?:string }) {
  useDisplayLanguage();
  const {status,feedback,copy}=useCopyFeedback(()=>api.copyChatText({text}));
  const label = customLabel ?? (code ? translate("コードをコピー") : translate("発言をコピー"));
  const Icon = status === "copied" ? Check : status === "failed" ? RefreshCw : Copy;
  return <button type="button" className="chat-copy" data-status={status} aria-description={feedback || label}
    aria-label={label} aria-disabled={status === "writing"} onMouseDown={event=>event.preventDefault()} onClick={copy}>
    <Icon aria-hidden/>
    <span role="status">{feedback}</span>
  </button>;
}

export const MessageText = memo(function MessageText({ api, text }: {api:Pick<ChatClient,"copyChatText"|"showCanvas"|"openAgentLink">;text:string}) {
  const [error,setError]=useState("");
  function localLink(href:string) {
    const id=canvasMeeting(href);
    if (!id && !parseAgentLink(href,"chat")) return;
    return ()=>{
      setError("");
      const opening=id ? api.showCanvas({id}) : api.openAgentLink({href});
      void opening.catch(reason=>setError(requestError(reason)));
    };
  }
  return <><ChatMarkdown content={text} localLink={localLink} renderCodeBlock={({ code, language, children }) =>
    <div className="chat-code">
      <div className="chat-code-bar"><bdi>{language}</bdi><CopyChatText api={api} text={code} code/></div>
      {children}
    </div>
  }/>{error && <p role="alert">{error}</p>}</>;
});
