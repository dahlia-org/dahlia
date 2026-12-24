import { KeyRound, Plus } from "lucide-react";
import { useLayoutEffect, useRef, useState } from "react";
import { piVariableLimit, type PiLaunchChange, type PiVariable } from "../../contract/pi-launch";
import { ConfirmButton } from "../ConfirmButton";
import { translate } from "../language";

type Props = {inline?:boolean; onEdit?:(existing:boolean)=>void; rows: PiVariable[]; save: (change: PiLaunchChange) => void; close?: () => void; clearError: () => void};

function VariableEditor({row, save, cancel}: Pick<Props, "save"> & {row?: PiVariable; cancel: () => void}) {
  const [name, setName] = useState(row?.name ?? "");
  const [value, setValue] = useState(row && !row.secret ? row.value : "");
  const [secret, setSecret] = useState(row?.secret ?? true);
  const nameInput = useRef<HTMLInputElement>(null);
  const valueInput = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => { (row ? valueInput : nameInput).current?.focus(); }, [row]);
  return <div className="pi-edit" onKeyDown={event => {
    if (event.key !== "Escape" || event.nativeEvent.isComposing) return;
    event.preventDefault();
    event.stopPropagation();
    cancel();
  }}>
    <label>{translate("変数名")}<input ref={nameInput} value={name} autoComplete="off" spellCheck={false} dir="ltr"
      placeholder="EXAMPLE_NAME" onChange={event => setName(event.target.value)}/></label>
    <label>{translate(row?.secret ? "新しい値" : "変数の値")}<input ref={valueInput} value={value} spellCheck={false} dir="ltr"
      type={secret ? "password" : "text"} autoComplete="off" onChange={event => setValue(event.target.value)}/></label>
    <label><input type="checkbox" checked={secret} onChange={event => setSecret(event.target.checked)}/>{translate("値をキーチェーンに保存")}</label>
    <small>{translate(secret ? "保存後は値を表示しません。変更するには新しい値を入力します。" : "値はこの Mac に平文で保存され、編集時に表示されます。")}</small>
    <div className="pi-actions">
      <button type="button" onClick={cancel}>{translate("キャンセル")}</button>
      <button type="button" className="pi-save" disabled={!name.trim() || !value}
        onClick={() => save({action: "set", id: row?.id, name, value, secret})}>{translate(row ? "変更を保存" : "追加")}</button>
    </div>
  </div>;
}

export function PiVariables({inline,onEdit,rows, save, close, clearError}: Props) {
  const [editing, edit] = useState<PiVariable | "new">();
  const add = useRef<HTMLButtonElement>(null);
  const editedRow = useRef<HTMLButtonElement>(null);
  const [focusId, setFocusId] = useState<string>();
  useLayoutEffect(() => {
    // Inline rows remount after each save; only reclaim focus that the remount dropped.
    if (!editing && (!inline || document.activeElement === document.body)) (editedRow.current ?? add.current)?.focus();
  }, [editing]);
  function show(row?: PiVariable | "new") {
    if (row) setFocusId(row === "new" ? undefined : row.id);
    clearError();
    onEdit?.(!!row && row !== "new");
    edit(row);
  }
  const addButton = <button type="button" ref={add} className="pi-secondary" disabled={rows.length >= piVariableLimit} onClick={() => show("new")}><Plus/>{translate("変数を追加")}</button>;
  return <>
    {inline && <div className="harness-heading"><h3>{translate("環境変数")}</h3>{!editing && addButton}</div>}
    {!inline && <p id="pi-launch-help">{translate("次の起動から、チャットや要約を含むすべての Pi プロセスに渡します。起動や接続を管理する変数は変更できません。")}</p>}
    {editing ? <VariableEditor row={editing === "new" ? undefined : editing} save={save} cancel={() => show()}/> : <>
      {!!rows.length && <ul className="pi-variables">{rows.map(row => <li key={row.id}>
        <code dir="ltr">{row.name}</code>
        {row.secret && <span aria-description={translate("キーチェーンに保存済み")}><KeyRound aria-label={translate("キーチェーンに保存済み")}/></span>}
        <button type="button" ref={row.id === focusId ? editedRow : undefined}
          onClick={() => show(row)} aria-label={translate("{0} を編集", row.name)}>{translate("編集")}</button>
        <ConfirmButton label={translate("変数を削除")} message={translate(row.secret ? "「{0}」とキーチェーンの値を削除しますか？" : "環境変数「{0}」を削除しますか？", row.name)}
          accept={() => save({action: "remove", id: row.id})}/>
      </li>)}</ul>}
      {rows.length >= piVariableLimit && <small>{translate("環境変数は32件までです。")}</small>}
      {!inline && <div className="pi-actions">
        {addButton}
        <button type="button" onClick={close}>{translate("完了")}</button>
      </div>}
    </>}
  </>;
}
