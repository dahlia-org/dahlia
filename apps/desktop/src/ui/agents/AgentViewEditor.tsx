import { createSignal } from "solid-js";
import { AppWindow, FileText, Unlink } from "@lucide/solid";
import type { AgentView } from "../../contract/agent-views";
import { EditorDialog } from "../EditorDialog";
import { language, translate } from "../language-core";

type Props={initial?:AgentView;save:(view?:AgentView)=>Promise<void>;close:()=>void};

export function AgentViewEditor({initial,save,close}:Props) {
  const [remove,confirm]=createSignal(false);
  const [app,setApp]=createSignal(!!initial?.command);
  const [name,setName]=createSignal(initial?.name.ja ?? "");
  const [english,setEnglish]=createSignal(initial?.name.en ?? "");
  const [path,setPath]=createSignal(initial?.path ?? "");
  const [command,setCommand]=createSignal(initial?.command ?? "");
  const [preview,setPreview]=createSignal(initial?.preview ?? "");
  const dirty=()=>app()!==!!initial?.command || name()!==(initial?.name.ja ?? "") || english()!==(initial?.name.en ?? "") ||
    path()!==(initial?.path ?? "") || command()!==(initial?.command ?? "") || preview()!==(initial?.preview ?? "");
  return <>{initial && remove() ? <EditorDialog title={translate("「{0}」の登録を解除しますか？",initial.name[language()])}
    destructive dirty={false} close={()=>confirm(false)} save={()=>save()} submit={translate("登録を解除")}>
    <p>{translate("一覧から取り除きます。ホームのファイルは残ります。")}</p><small>{initial.path}</small>
  </EditorDialog> : <EditorDialog title={translate(initial ? "ビューを編集" : "ビューを追加")} dirty={dirty()} close={close} focus="view-name"
    disabled={!name().trim() || !path().trim() || (app() && !command().trim())} submit={translate("ビューを保存")}
    save={()=>save({name:{ja:name().trim(),en:english().trim() || name().trim()},path:path().trim(),
      ...(app() ? {command:command().trim(),preview:preview().trim() || undefined} : {})})}>
    <div class="view-kind" role="group" aria-label={translate("ビューの種類")}>
      <button type="button" aria-pressed={app() ? "false":"true"} onClick={()=>setApp(false)}><FileText/>{translate("静的ファイル")}</button>
      <button type="button" aria-pressed={app() ? "true":"false"} onClick={()=>setApp(true)}><AppWindow/>{translate("ローカルアプリ")}</button>
    </div>
    <div class="view-names">
      <label data-setting="view-name">{translate("表示名")}<input name="ja" required maxlength={128} value={name()} onInput={event=>setName(event.currentTarget.value)}/></label>
      <label>{translate("英語の表示名（任意）")}<input name="en" maxlength={128} value={english()} onInput={event=>setEnglish(event.currentTarget.value)}/></label>
    </div>
    <label>{translate("ホームからのパス")}<input name="path" required spellcheck={false} placeholder={app() ? "views/dashboard" : "views/index.html"}
      value={path()} onInput={event=>setPath(event.currentTarget.value)}/></label>
    {app() ? <>
      <label>{translate("起動コマンド")}<input name="command" required spellcheck={false} placeholder="npm run dev" value={command()} onInput={event=>setCommand(event.currentTarget.value)}/></label>
      <label>{translate("アプリ内の表示先（任意）")}<input name="preview" placeholder="/" value={preview()} onInput={event=>setPreview(event.currentTarget.value)}/></label>
      <small>{translate("アプリの場合は views/ 内のフォルダを指定し、Node.js と依存ファイルを事前に用意してください。起動には毎回確認が必要です。")}</small>
    </> : <small>{translate("work/ または views/ に、4 MiB 以内の HTML・Markdown を別途用意してください。スクリプトや外部読み込みは無効です。登録を解除してもファイルは残ります。")}</small>}
    {initial && <button type="button" class="editor-remove" onClick={()=>confirm(true)}><Unlink/>{translate("登録を解除")}</button>}
  </EditorDialog>}</>;
}
