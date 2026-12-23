import { useRef, useState } from "react";
import { Pencil, Plus, Tags, X } from "lucide-react";
import type { Client } from "../contract/api";
import { checkedLabels, tagKey, type SavedLabels } from "../contract/meeting-labels";
import { EditorDialog } from "./EditorDialog";
import { translate } from "./language";
import "./meeting-labels.css";

type Props = {
  api: Pick<Client, "organize">; id: string; labels?: SavedLabels; trashed: boolean;
  notify: (message: string) => void;
};

function TagList({tags, remove}: {tags: string[]; remove?: (tag:string) => void}) {
  if (!tags.length) return null;
  return <ul className="meeting-tags" aria-label={translate("タグ")}>
    {tags.map(tag => <li key={tag}><span>{tag}</span>{remove &&
      <button type="button" onClick={() => remove(tag)} aria-label={translate("タグ「{0}」を削除", tag)}><X/></button>}
    </li>)}
  </ul>;
}

function LabelEditor({api, id, labels, notify, close}: Props & {close: () => void}) {
  const [initial] = useState(labels);
  const [description, describe] = useState(initial?.description ?? "");
  const [tags, setTags] = useState(initial?.tags ?? []);
  const [entry, setEntry] = useState("");
  const input = useRef<HTMLInputElement>(null);
  const stale = initial?.revision !== labels?.revision;
  const dirty = description !== (initial?.description ?? "") || !!entry.trim() || JSON.stringify(tags) !== JSON.stringify(initial?.tags ?? []);
  const duplicate = !!entry.trim() && tags.some(tag => tagKey(tag) === tagKey(entry));
  const warning = duplicate ? translate("このタグは追加済みです。") : tags.length >= 100 && entry.trim() ? translate("タグは100件までです。") : "";

  function add() {
    if (!entry.trim() || warning) return;
    setTags([...tags, entry.trim()]);
    setEntry("");
    input.current?.focus();
  }

  async function save() {
    const values = checkedLabels(description, entry.trim() ? [...tags, entry] : tags);
    await api.organize({id, labels:{...values, expected:initial?.revision ?? null}});
    close();
    notify(translate("説明とタグを保存しました"));
  }

  return <EditorDialog title={translate("説明とタグを編集")} submit={translate("変更を保存")} dirty={dirty} save={save}
    close={close} disabled={!dirty || stale || !!warning} focus="description">
    <label data-setting="description" className="label-description">{translate("会議の説明")}<small>{description.length} / 240</small>
      <input name="description" maxLength={240} value={description} placeholder={translate("会議の目的や決まったこと")}
        onChange={event => describe(event.target.value)}/>
    </label>
    <div className="tag-field">
      <label htmlFor="meeting-tag">{translate("タグ")}</label>
      <TagList tags={tags} remove={removed => { setTags(tags.filter(tag => tag !== removed)); input.current?.focus(); }}/>
      <div className="tag-input">
        <input ref={input} id="meeting-tag" maxLength={120} value={entry} onChange={event => setEntry(event.target.value)}
          placeholder={translate("入力して Enter で追加")} aria-invalid={!!warning} aria-describedby={warning ? "tag-warning" : undefined}
          onKeyDown={event => {
            if (event.key !== "Enter" || event.nativeEvent.isComposing || event.keyCode === 229) return;
            event.preventDefault();
            add();
          }}/>
        <button type="button" disabled={!entry.trim() || !!warning} onClick={add}><Plus/>{translate("追加")}</button>
      </div>
      {warning && <small id="tag-warning" role="alert">{warning}</small>}
    </div>
    {stale ? <div className="label-conflict" role="alert">
      {translate("別の操作で更新されました。下書きをコピーしてから、最新の内容を開いてください。")}
      <button type="button" onClick={close}>{translate("下書きを破棄して最新の内容を表示")}</button>
    </div> : <small>{translate("説明とタグは会議検索に使われ、許可した AI ツールからも参照できます。")}</small>}
  </EditorDialog>;
}

export function MeetingLabels(props: Props) {
  const [editing, setEditing] = useState(false);
  const {labels, trashed} = props;
  const empty = !labels?.description && !labels?.tags.length;
  if (empty && trashed) return null;
  return <section className="meeting-labels" aria-label={translate("説明とタグ")}>
    <div className="label-heading">
      <h3><Tags/>{translate("説明とタグ")}</h3>
      {!trashed && <button type="button" className="quiet" aria-label={translate("説明とタグを編集")} onClick={() => setEditing(true)}>
        {empty ? <><Plus/>{translate("追加")}</> : <><Pencil/>{translate("編集")}</>}
      </button>}
    </div>
    {empty && <p className="label-hint">{translate("目的やキーワードを添えて、あとから会議を見つけやすくします。")}</p>}
    {labels?.description && <p>{labels.description}</p>}
    {labels && <TagList tags={labels.tags}/>}
    {editing && !trashed && <LabelEditor {...props} close={() => setEditing(false)}/>}
  </section>;
}
