import { useState } from "react";
import type { Client } from "../../contract/api";
import type { Project } from "../../contract/library";
import { defaultProjectAppearance } from "../../contract/project-appearance";
import { ConfirmButton } from "../ConfirmButton";
import { EditorDialog } from "../EditorDialog";
import { requestError, translate } from "../language";
import { AppearancePicker } from "./AppearancePicker";
import { ProjectMark } from "./ProjectMark";

type Props = {
  api: Pick<Client, "project" | "removeProject">;
  project?: Project;
  done: (id?: string) => void;
  close: () => void;
};

export function ProjectEditor({api, project, done, close}: Props) {
  const [expected] = useState(project);
  const initial = expected?.appearance ?? defaultProjectAppearance;
  const [appearance, change] = useState(initial);
  const [name, setName] = useState(expected?.name ?? "");
  const [instructions, setInstructions] = useState(expected?.instructions ?? "");
  const [removing, setRemoving] = useState(false);
  const [error, setError] = useState("");
  const dirty = name !== (expected?.name ?? "") || instructions !== (expected?.instructions ?? "") ||
    initial.icon !== appearance.icon || initial.color !== appearance.color;

  async function remove() {
    if (!expected || removing) return;
    setRemoving(true);
    try { await api.removeProject({id: expected.id, expected}); done(); }
    catch (reason) { setError(requestError(reason)); setRemoving(false); }
  }

  return <EditorDialog title={expected ? translate("プロジェクトを編集") : translate("新規プロジェクト")}
    submit={expected ? translate("変更を保存") : translate("プロジェクトを作成")} dirty={dirty} close={close}
    disabled={!dirty || !name.trim()} busy={removing} error={error}
    save={async () => done(await api.project({id: expected?.id, expected, name, instructions, appearance}))}>
    <div className="project-name"><ProjectMark appearance={appearance}/>
      <label>{translate("プロジェクト名")}<input name="name" autoFocus required maxLength={120} value={name}
        onChange={event => setName(event.target.value)} placeholder={translate("例：製品開発")}/></label>
    </div>
    <AppearancePicker value={appearance} change={change}/>
    <label>{translate("AI への指示")} <small>{translate("任意")}</small>
      <textarea name="instructions" value={instructions} onChange={event => setInstructions(event.target.value)}
        placeholder={translate("例：要約では決定事項と担当者を優先する")}/></label>
    {expected && <div className="project-delete"><ConfirmButton disabled={removing} label={translate("プロジェクトを削除")}
      message={translate("「{0}」を削除しますか？ 会議は残り、プロジェクトの所属が外れます。", expected.name)} accept={remove}/></div>}
  </EditorDialog>;
}
