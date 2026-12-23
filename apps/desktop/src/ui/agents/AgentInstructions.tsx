import { useState } from "react";
import { Eye, Pencil } from "lucide-react";
import { emptyMemory } from "../../contract/assistant";
import { ChatMarkdown } from "../../../../../packages/ui/src/screens/ChatMarkdown";
import { translate } from "../language";

type Props = {memory?: boolean; compact?:boolean; text: string; startEditing?:boolean; update: (value: string) => void};

export function AgentInstructions({memory, compact, text, startEditing, update}: Props) {
  const [editing, setEditing] = useState(!text || !!startEditing);
  const label = memory ? translate("メモリー（8,000 文字以内）") : translate("役割と指示（SOUL.md）");
  const length = Array.from(text).length;
  return <section className="agent-instructions" aria-label={label} data-setting={memory ? "agent.memory" : "agent.soul"}>
    <div className="agent-instruction-heading">
      <b>{memory ? "MEMORY.md" : "SOUL.md"}</b>
      {memory && <small data-invalid={length > 8000}>{length.toLocaleString()} / 8,000</small>}
      <button className="quiet" type="button" aria-pressed={editing} onClick={() => setEditing(!editing)}>
        {editing ? <><Eye/>{translate("プレビュー")}</> : <><Pencil/>{translate("編集")}</>}
      </button>
    </div>
    {editing ? <textarea rows={memory ? 8 : 4} value={text} aria-label={label} placeholder={translate("何を、どのように手伝う Agent ですか？")}
      onChange={event => update(event.target.value)}/> : compact && memory && text===emptyMemory
        ? <small>{translate("未設定")}</small> : <ChatMarkdown content={text}/>}
    {memory && editing && <small>{translate("4 つの見出しを残して編集してください。")}</small>}
  </section>;
}
