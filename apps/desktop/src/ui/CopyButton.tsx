import { createSignal, onCleanup } from "solid-js";
import { Check, Copy, Link2, RefreshCw } from "@lucide/solid";
import { createTranslator } from "./language";

export function CopyButton(props:{label:string;link?:boolean;write:()=>Promise<void>}) {
  const t = createTranslator();
  const [status,setStatus] = createSignal<"ready"|"writing"|"copied"|"failed">("ready");
  let timer:ReturnType<typeof setTimeout>;
  let closed = false, writing = false;
  onCleanup(()=>{closed=true;clearTimeout(timer);});
  async function copy() {
    if (writing) return;
    writing = true;
    clearTimeout(timer);
    setStatus("writing");
    try {
      await props.write();
      if (closed) return;
      setStatus("copied");
      timer = setTimeout(()=>setStatus("ready"),1800);
    } catch {if (!closed) setStatus("failed");}
    finally {writing=false;}
  }
  const feedback = ()=>status()==="copied" ? t("コピーしました") : status()==="failed" ? t("コピーできませんでした。再試行") : "";
  return <button type="button" class={props.link ? "agent-link electrobun-webkit-app-region-no-drag" : "chat-copy"} data-status={status()}
    aria-description={feedback() || props.label} aria-label={props.label}
    aria-disabled={status()==="writing" ? "true" : "false"} onMouseDown={event=>event.preventDefault()} onClick={copy}>
    {status()==="copied" ? <Check aria-hidden="true"/> : status()==="failed" ? <RefreshCw aria-hidden="true"/> : !props.link ? <Copy aria-hidden="true"/> : <Link2 aria-hidden="true"/>}
    <span role="status">{feedback()}</span>
  </button>;
}
