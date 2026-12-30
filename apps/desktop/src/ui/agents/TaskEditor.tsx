import { useState } from "react";
import type { Client } from "../../contract/api";
import type { Agent } from "../../contract/assistant";
import { workerMeetingTools } from "../../contract/agent-tools";
import { translate } from "../language";
import { meetingAccessDescription } from "../meeting-access";
import { EditorDialog } from "../EditorDialog";

type Props = {api:Client; agent:Agent; close:()=>void; saved:()=>void};

export function TaskEditor({api,agent,close,saved}:Props) {
  const [prompt,setPrompt]=useState("");
  const tools = workerMeetingTools(agent.bundle?.tools,agent.workerDenied);
  const reviewKey = JSON.stringify([agent.id,agent.revision,tools]);
  const [approvedScope,approve] = useState<string>();
  const sharing = !!tools.length && approvedScope===reviewKey;
  const title=translate("タスクを依頼");
  async function save() {
    await api.assignTask({agent:agent.id,prompt,meetingTools:sharing ? tools : undefined});
    saved();
  }
  return <EditorDialog title={title} submit={title} close={close} dirty={!!prompt} save={save}
    disabled={!prompt.trim() || agent.paused || agent.workerDenied===null}>
    <b>{agent.name}</b>
    <label>{translate("実行する指示")}<textarea autoFocus aria-label={translate("実行する指示")} rows={6} required maxLength={32000}
      value={prompt} onChange={change => setPrompt(change.target.value)}/></label>
    <small>{translate("アプリ起動中、録音・文字起こしが終わってから実行します。指示と役割を設定中のモデルに送ります。メモリーは送りません。")}</small>
    {tools.length ? <label className="agent-sharing"><input type="checkbox" checked={sharing}
      onChange={event=>approve(event.target.checked ? reviewKey : undefined)}/>
      {translate("今回だけ全会議の読み取りを許可")}<small>{meetingAccessDescription(tools)}</small></label>
      : <small>{agent.workerDenied === null ? translate("禁止設定を読み込めません。再設定するまでタスクは実行できません。")
        : translate("このタスクでは会議検索が禁止されています。")}</small>}
  </EditorDialog>;
}
