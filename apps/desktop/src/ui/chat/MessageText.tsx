import { createSignal, Show } from "solid-js";
import type { ChatClient } from "../../contract/chat-window";
import { createTranslator } from "../language";
import { requestError } from "../language-core";
import { CopyButton } from "../CopyButton";
import { ChatMarkdown } from "../../../lib/screens/ChatMarkdown";
import { canvasMeeting } from "../../contract/canvas-link";
import { parseAgentLink } from "../../contract/agent-link";

export function MessageText(props:{api:Pick<ChatClient,"showCanvas"|"openAgentLink"|"copyChatText">;text:string}) {
  const t=createTranslator();
  const [error,fail]=createSignal("");
  function localLink(href:string) {
    const id=canvasMeeting(href);
    if (!id && !parseAgentLink(href,"chat")) return;
    return ()=>{
      fail("");
      const opening=id ? props.api.showCanvas({id}) : props.api.openAgentLink({href});
      void opening.catch(reason=>fail(requestError(reason)));
    };
  }
  return <>
    <ChatMarkdown content={props.text} localLink={localLink} renderCodeBlock={({code,language,children})=>
      <div class="chat-code">
        <div class="chat-code-bar"><bdi>{language}</bdi>
          <CopyButton label={t("コードをコピー")} write={()=>props.api.copyChatText({text:code})}/>
        </div>
        {children}
      </div>
    }/>
    <Show when={error()}><p role="alert">{error()}</p></Show>
  </>;
}
