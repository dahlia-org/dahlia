import { createMemo, createSignal, Show } from "solid-js";
import type { Client } from "../../contract/api";
import { workerMeetingTools } from "../../contract/agent-tools";
import { EditorDialog } from "../EditorDialog";
import { createLanguage, createTranslator } from "../language";
import { meetingAccessDescription } from "../meeting-access";
import { inboxQuery } from "./inbox-query";

type Props={api:Pick<Client,"agentProfile"|"assignTask">;changes:EventTarget;agent:string;close:()=>void;saved:()=>void};

export function TaskEditor(props:Props) {
  const {api,agent}=props;
  const t=createTranslator(),language=createLanguage();
  const [prompt,edit]=createSignal("");
  const [approved,approve]=createSignal<string>();
  const profile=inboxQuery(props.changes,()=>api.agentProfile({id:agent}),event=>event.kind==="agents" && (!event.id || event.id===agent));
  profile.watch();
  const tools=createMemo(()=>{
    const owner=profile.data();
    return owner ? workerMeetingTools(owner.bundle?.tools,owner.workerDenied) : [];
  });
  const scope=()=>JSON.stringify([agent,profile.data()?.revision,tools()]);
  const sharing=()=>!!tools().length && approved()===scope();
  async function save() {
    await api.assignTask({agent,prompt:prompt(),meetingTools:sharing() ? tools() : undefined});
    props.saved();
  }
  return <EditorDialog title={t("タスクを依頼")} submit={t("タスクを依頼")} close={props.close} dirty={!!prompt()} save={save}
    disabled={!prompt().trim() || !profile.data() || profile.loading() || !!profile.error() || !!profile.data()?.paused || profile.data()?.workerDenied===null}>
    {profile.error() && <p role="alert">{profile.error()} <button type="button" onClick={profile.refresh}>{t("再試行")}</button></p>}
    <Show when={profile.data()} fallback={!profile.error() && <p role="status">{t("読み込み中…")}</p>}>{owner=><>
      <b>{owner().name}</b>
      {owner().paused && <small role="alert">{t("自動実行は停止中です。Bot の設定から有効にできます。")}</small>}
      <label>{t("実行する指示")}<textarea autofocus aria-label={t("実行する指示")} rows={6} required maxlength={32000}
        value={prompt()} onInput={event=>edit(event.currentTarget.value)}/></label>
      <small>{t("アプリ起動中、録音・文字起こしが終わってから実行します。指示と役割を設定中のモデルに送ります。メモリーは送りません。")}</small>
      {tools().length ? <label class="agent-sharing"><input type="checkbox" checked={sharing()}
        onChange={event=>approve(event.currentTarget.checked ? scope():undefined)}/>
        {t("今回だけ全会議の読み取りを許可")}<small>{(language(),meetingAccessDescription(tools()))}</small></label>
        : <small>{owner().workerDenied===null ? t("禁止設定を読み込めません。再設定するまでタスクは実行できません。")
          : t("このタスクでは会議検索が禁止されています。")}</small>}
    </>}</Show>
  </EditorDialog>;
}
