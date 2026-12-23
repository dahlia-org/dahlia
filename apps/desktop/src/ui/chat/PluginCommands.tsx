import { useEffect, useLayoutEffect, useRef, useState } from "react";
import type { PluginCommand, PluginChatRequests } from "../../contract/chat-plugins";
import type { RequestClient } from "../../contract/request";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError, translate } from "../language";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import "./plugin-commands.css";

type Client = RequestClient<PluginChatRequests>;

export function usePluginCommands(api:Client, changes:EventTarget, fail:(message:string)=>void) {
  const [commands, setCommands] = useState<PluginCommand[]>([]);
  useEffect(() => {
    const request = latestRequest();
    const refresh = () => request.run(() => api.pluginCommands({}), setCommands, reason => {
      setCommands([]);
      fail(requestError(reason));
    });
    const stop = observeWorkspace(changes, change => { if (change.kind === "plugins") void refresh(); });
    void refresh();
    return () => { request.cancel(); stop(); };
  }, [api, changes, fail]);
  return commands;
}

function pluginDraft(command:PluginCommand, body:string, question:string) {
  return `[${command.plugin} · ${command.name}]\n${body}\n\n${question}`;
}

type Props = {
  api:Client; command:PluginCommand; disabled:boolean; prompt:string;
  insert:(text:string)=>void; close:()=>void;
};

export function PluginInsertion({api,command,disabled,prompt,insert,close}:Props) {
  const ref = useRef<HTMLDialogElement>(null);
  const [body,setBody] = useState("");
  const [error,setError] = useState("");
  const [busy,setBusy] = useState(false);
  const {id,plugin,name} = command;
  useLayoutEffect(() => {
    const dialog = ref.current!;
    dialog.showModal();
    let active = true;
    api.pluginText({id}).then(text => { if (active) setBody(text); }, reason => { if (active) setError(requestError(reason)); });
    return () => { active = false; dialog.close(); };
  }, [id,api]);

  function cancel() {
    ref.current?.close();
    close();
  }

  async function useInDraft() {
    if (disabled || busy || !body) return;
    setBusy(true);
    try {
      const current = await api.pluginText({id});
      if (!ref.current?.open) return;
      if (current !== body) throw new Error(translate("プラグインの確認をやり直してください。"));
      insert(pluginDraft(command, current, prompt));
    } catch (reason) { setError(requestError(reason)); setBusy(false); }
  }

  return <dialog className="plugin-insertion settings" ref={ref} aria-labelledby="plugin-command"
    onClick={event => { if (clickedBackdrop(event)) cancel(); }} onCancel={event => { event.preventDefault(); cancel(); }}>
    <div><small>{plugin} · {translate(command.kind === "skill" ? "スキル" : "プロンプト")}</small><h2 id="plugin-command"><bdi>{name}</bdi></h2></div>
    {body ? <pre dir="auto">{body}</pre> : !error && <small role="status">{translate("読み込み中…")}</small>}
    <p>{translate("下書きの先頭に追加します。送信前に編集できます。")}</p>
    {error && <p role="alert">{error}</p>}
    <div className="actions">
      <button type="button" onClick={cancel}>{translate("キャンセル")}</button>
      <button type="button" className="primary" disabled={!body || !!error || disabled || busy} onClick={useInDraft}>{translate("下書きに追加")}</button>
    </div>
  </dialog>;
}
