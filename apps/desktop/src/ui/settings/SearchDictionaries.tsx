import { BookOpen, Check, CircleAlert, Download, FolderOpen, RefreshCw, Upload, X } from "@lucide/solid";
import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { RequestClient } from "../../contract/request";
import type { DictionaryRequests, DictionaryStatus } from "../../contract/search-dictionary";
import { createLanguage, createTranslator } from "../language";
import { activeName, compatible, indexStatus, megabytes } from "./dictionary-status";
import { dictionaryControls, type DictionaryState } from "./dictionary-controls";
import "./dictionaries.css";

type Controls = ReturnType<typeof dictionaryControls>;
type Props = {api: RequestClient<DictionaryRequests>; disabled: boolean};
type SectionProps = {status: DictionaryStatus; controls: Controls; busy:boolean; refreshing:boolean};

function DictionaryEditor(props:SectionProps) {
  const translate=createTranslator(),language=createLanguage();
  const {controls}=props;
  const [draft,setChoice]=createSignal<string>();
  const chosen=()=>props.status.selected.system ?? "";
  const choice=()=>draft() ?? chosen();
  createEffect(chosen,()=>setChoice(undefined));
  const current=createMemo(()=>{language();return activeName(props.status);});
  const selected = () => props.status.releases.find(release => release.id === choice());
  const download = () => selected() && !selected()?.installed;
  return <>
  <div class="dictionary-current"><BookOpen aria-hidden="true"/>{translate("使用中：{0}", current())}</div>
  <div class="dictionary-system">
    <div class="dictionary-label">
      <label for="search-dictionary">{translate("日本語の解析辞書")}</label>
      <button type="button" disabled={props.refreshing || props.busy} onClick={controls.refresh}>
        <RefreshCw aria-hidden="true"/>{translate(props.refreshing ? "更新中…" : "一覧を更新")}
      </button>
    </div>
    <div class="dictionary-picker">
      <select id="search-dictionary" value={choice()} disabled={props.busy} onChange={event => setChoice(event.currentTarget.value)}>
        <option value="">{translate("内蔵 IPADIC")}</option>
        {choice() && !selected() && <option value={choice()} disabled selected>{translate("辞書が見つかりません")}</option>}
        <For each={props.status.releases}>{({id, version, installed, size}) => <option value={id} selected={choice()===id} disabled={!compatible(version)}>
          NEologd {version} · {!compatible(version) ? translate("非対応") : installed ? translate("取得済み") : megabytes(size)}
        </option>}</For>
      </select>
      {choice() !== chosen() && <button type="button" disabled={props.busy || !!choice() && !selected()}
        onClick={() => void controls.change("select", choice() || null)}>
        {download() && <Download aria-hidden="true"/>}{translate(download() ? "取得して選択" : "この辞書を選択")}
      </button>}
    </div>
    {!props.refreshing && props.status.cached && <small>{translate("オンラインの一覧を取得できないため、保存済みの候補を表示しています。")}</small>}
  </div>
  <Show when={props.status.revision} keyed>{_revision=><UserDictionary {...props}/>}</Show>
  <IndexStatus {...props} choosing={choice() !== chosen()}/>
  </>;
}

function UserDictionary(props: SectionProps) {
  const translate=createTranslator();
  const {controls}=props;
  const [clearing, setClearing] = createSignal(false);
  let dialog!:HTMLDialogElement;
  function confirm(clear: boolean) {
    if (!clear && !props.status.entries && !props.status.invalid) return void controls.change("import");
    setClearing(clear);
    dialog.showModal();
  }
  return <div class="dictionary-user">
    <div class="dictionary-label">
      <h3>{translate("ユーザー辞書")} <span>{!props.status.invalid && translate("{0} 語", props.status.entries)}</span></h3>
      <button type="button" onClick={controls.reveal}><FolderOpen aria-hidden="true"/>{translate("Finder で表示")}</button>
    </div>
    <div class="actions">
      <button type="button" disabled={props.busy} onClick={() => confirm(false)}><Upload aria-hidden="true"/>{translate("CSV を取り込む")}</button>
      {(props.status.invalid || props.status.entries > 0) && <button type="button" disabled={props.busy} onClick={() => confirm(true)}>{translate("辞書を解除")}</button>}
    </div>
    <details><summary>{translate("ユーザー辞書の書き方")}</summary>
      <small>{translate("UTF-8、ヘッダーなし、10 MiB まで。1 行に「表層形,品詞,読み」または IPADIC 形式の 13 列を記入します。")}</small>
      <code>Databricks,カスタム名詞,データブリックス</code>
      <small>{translate("取り込み元の変更は同期されません。Finder から user-dict.csv を編集した後は、一覧を更新してください。")}</small>
    </details>
    <dialog ref={dialog} class="settings dictionary-confirm" aria-labelledby="confirm-dictionary">
      <h2 id="confirm-dictionary">{translate(clearing() ? "ユーザー辞書を解除しますか？" : "ユーザー辞書を置き換えますか？")}</h2>
      <p>{translate(clearing() ? "保存中の CSV を空にします。検索には再構築するまで今の辞書を使います。"
        : "選んだ CSV ですべての登録語を置き換えます。追加ではありません。")}</p>
      <div class="actions">
        <button type="button" autofocus onClick={() => dialog.close()}>{translate("キャンセル")}</button>
        <button type="button" class={clearing() ? "remove-dictionary" : ""} onClick={() => {
          dialog.close();
          void controls.change(clearing() ? "clear" : "import");
        }}>{translate(clearing() ? "解除する" : "CSV を選択")}</button>
      </div>
    </dialog>
  </div>;
}

function IndexStatus(props: SectionProps & {choosing: boolean}) {
  const translate=createTranslator(),language=createLanguage();
  const {controls}=props;
  const info=createMemo(()=>{language();return indexStatus(props.status,props.choosing);});
  return <div class="dictionary-index" data-pending={info().pending || undefined}>
    <div aria-live="polite">
      {info().message && <span class={info().error ? "dictionary-error" : ""}>{info().message}</span>}
      {info().running && <progress aria-label={info().message ?? ""} max={info().task?.total} value={info().task?.received}/>}
      {!info().running && info().warning && info().warning !== info().message && <span class="dictionary-error">{info().warning}</span>}
      {!info().running && props.choosing && <span>{translate("辞書の選択を確定してから再構築してください。")}</span>}
      {!info().running && !info().warning && !props.choosing && (info().pending ? <span>{translate("再構築すると、変更した辞書がアプリと Local MCP の検索に反映されます。")}</span>
        : info().remaining ? <span>{translate("索引を更新中 · 残り {0} 件", info().remaining)}</span> : !info().message && <span><Check aria-hidden="true"/>{translate("辞書は適用済みです。")}</span>)}
    </div>
    {info().running ? <button type="button" onClick={controls.cancel}><X aria-hidden="true"/>{translate("中止")}</button>
      : <button class="rebuild-index" type="button" disabled={props.choosing || props.busy || info().invalid}
        onClick={() => void controls.change("rebuild")}>{translate("全文検索を再構築")}</button>}
  </div>;
}

export function SearchDictionaries(props:Props) {
  const translate=createTranslator();
  const [state,display]=createSignal<DictionaryState>({});
  const controls=dictionaryControls(props.api,display);
  createEffect(()=>true,()=>{void controls.refresh();});
  onCleanup(()=>{controls.stop();});
  return <fieldset class="details search-dictionaries" disabled={props.disabled}>
    <legend>{translate("検索辞書")}</legend>
    <Show when={state().error}><div class="dictionary-error actions" role="alert"><CircleAlert aria-hidden="true"/>{translate("検索辞書を読み込めませんでした。")}
      <button type="button" disabled={state().refreshing} onClick={controls.refresh}>{translate("再試行")}</button></div></Show>
    <Show when={state().status} fallback={!state().error && <small>{translate("読み込み中…")}</small>}>{status=>
      <DictionaryEditor status={status()} controls={controls} refreshing={!!state().refreshing} busy={!!state().busy}/>}
    </Show>
  </fieldset>;
}
