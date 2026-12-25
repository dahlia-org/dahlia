import { Info } from "lucide-react";
import { useId, useState } from "react";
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
  const picker=useId(), help=useId(), description=useId();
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
    <div className="project-name">
      <button type="button" className="project-icon" popoverTarget={picker} aria-label={translate("アイコンと色")}>
        <ProjectMark appearance={appearance}/>
      </button>
      <div id={picker} className="project-popover" popover="auto" role="group" aria-label={translate("アイコンと色")}>
        <AppearancePicker value={appearance} change={change}/>
      </div>
      <input name="name" autoFocus required maxLength={120} value={name} aria-label={translate("プロジェクト名")}
        onChange={event => setName(event.target.value)} placeholder={translate("プロジェクト名")}/>
    </div>
    <div className="project-description">
      <label htmlFor={description}>{translate("プロジェクトの説明")} <small>{translate("任意")}</small></label>
      <button type="button" className="project-help" popoverTarget={help} aria-label={translate("プロジェクトの説明について")}><Info/></button>
      <div id={help} className="project-popover" popover="auto">
        {translate("このプロジェクトに属するミーティングを要約するとき、AI はここに書かれた背景や目的を考慮します。")}
      </div>
      <textarea id={description} name="instructions" value={instructions} onChange={event => setInstructions(event.target.value)}
        placeholder={translate("例：新製品の発売に向けて、開発と営業の進捗を共有するプロジェクト")}/>
    </div>
    {expected && <div className="project-delete"><ConfirmButton disabled={removing} label={translate("プロジェクトを削除")}
      message={translate("「{0}」を削除しますか？ 会議は残り、プロジェクトの所属が外れます。", expected.name)} accept={remove}/></div>}
  </EditorDialog>;
}
