import { KeyRound, Plus } from "@lucide/solid";
import { createSignal, createEffect, Show } from "solid-js";
import { piVariableLimit, type PiLaunchChange, type PiVariable } from "../../contract/pi-launch";
import { Confirm } from "../ConfirmButton";
import { createTranslator } from "../language";

type Props = {rows: PiVariable[]; save: (change: PiLaunchChange) => void; close: () => void; clearError: () => void};

function VariableEditor({row, save, cancel}: Pick<Props, "save"> & {row?: PiVariable; cancel: () => void}) {
  const translate=createTranslator();
  const [name, setName] = createSignal(row?.name ?? "");
  const [value, setValue] = createSignal(row && !row.secret ? row.value : "");
  const [secret, setSecret] = createSignal(row?.secret ?? true);
  let nameInput!:HTMLInputElement;
  let valueInput!:HTMLInputElement;
  createEffect(()=>true,()=> { (row ? valueInput : nameInput).focus(); });
  return <div class="pi-edit" onKeyDown={event => {
    if (event.key !== "Escape" || event.isComposing) return;
    event.preventDefault();
    event.stopPropagation();
    cancel();
  }}>
    <label>{translate("変数名")}<input ref={nameInput} value={name()} autocomplete="off" spellcheck={false} dir="ltr"
      placeholder="EXAMPLE_NAME" onInput={event => setName(event.currentTarget.value)}/></label>
    <label>{translate(row?.secret ? "新しい値" : "変数の値")}<input ref={valueInput} value={value()} spellcheck={false} dir="ltr"
      type={secret() ? "password" : "text"} autocomplete="off" onInput={event => setValue(event.currentTarget.value)}/></label>
    <label><input type="checkbox" checked={secret()} onChange={event => setSecret(event.currentTarget.checked)}/>{translate("値をキーチェーンに保存")}</label>
    <small>{translate(secret() ? "保存後は値を表示しません。変更するには新しい値を入力します。" : "値はこの Mac に平文で保存され、編集時に表示されます。")}</small>
    <div class="pi-actions">
      <button type="button" onClick={cancel}>{translate("キャンセル")}</button>
      <button type="button" class="pi-save" disabled={!name().trim() || !value()}
        onClick={() => save({action: "set", id: row?.id, name:name(), value:value(), secret:secret()})}>{translate(row ? "変更を保存" : "追加")}</button>
    </div>
  </div>;
}

export function PiVariables({rows, save, close, clearError}: Props) {
  const translate=createTranslator();
  const [editing, edit] = createSignal<PiVariable | "new">();
  let add!:HTMLButtonElement;
  let focusId:string|undefined;
  createEffect(editing,item=>{
    if (!item) (Array.from(add.closest("fieldset")!.querySelectorAll<HTMLButtonElement>("[data-variable]")).find(button=>button.dataset.variable===focusId) ?? add).focus();
  });
  function show(row?: PiVariable | "new") {
    if (row) focusId=row==="new" ? undefined : row.id;
    clearError();
    edit(row);
  }
  const addButton = <button type="button" ref={add} class="pi-secondary" disabled={rows.length >= piVariableLimit} onClick={() => show("new")}><Plus/>{translate("変数を追加")}</button>;
  return <>
    <p id="pi-launch-help">{translate("次の起動から、チャットや要約を含むすべての Pi プロセスに渡します。起動や接続を管理する変数は変更できません。")}</p>
    <Show when={editing()} keyed fallback={<>
      {!!rows.length && <ul class="pi-variables">{rows.map(row => <li>
        <code dir="ltr">{row.name}</code>
        {row.secret && <span aria-description={translate("キーチェーンに保存済み")}><KeyRound aria-label={translate("キーチェーンに保存済み")}/></span>}
        <button type="button" data-variable={row.id}
          onClick={() => show(row)} aria-label={translate("{0} を編集", row.name)}>{translate("編集")}</button>
        <Confirm disabled={false} label={translate("変数を削除")} message={translate(row.secret ? "「{0}」とキーチェーンの値を削除しますか？" : "環境変数「{0}」を削除しますか？", row.name)}
          run={() => save({action: "remove", id: row.id})}/>
      </li>)}</ul>}
      {rows.length >= piVariableLimit && <small>{translate("環境変数は32件までです。")}</small>}
      <div class="pi-actions">
        {addButton}
        <button type="button" onClick={close}>{translate("完了")}</button>
      </div>
    </>}>{row=><VariableEditor row={row==="new" ? undefined : row} save={save} cancel={()=>show()}/>}</Show>
  </>;
}
