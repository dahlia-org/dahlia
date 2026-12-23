import { BookOpen, Check, CircleAlert, Download, FolderOpen, RefreshCw, Upload, X } from "lucide-react";
import { useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import type { DictionaryRequests, DictionaryStatus, DictionaryTask } from "../../contract/search-dictionary";
import { translate } from "../language";
import { useSearchDictionaries } from "./useSearchDictionaries";

type Controls = ReturnType<typeof useSearchDictionaries>;
type Props = {api: RequestClient<DictionaryRequests>; disabled: boolean};
const compatible = (version: string) => version.startsWith("6.");
const included = () => translate("内蔵 IPADIC");
const megabytes = (size: number) => `${Math.ceil(size / 1_000_000)} MB`;

function activeName(status: DictionaryStatus) {
  const {system, user} = status.active;
  const version = status.releases.find(release => release.id === system)?.version;
  const name = !system ? included() : version ? `NEologd ${version}` : translate("辞書が見つかりません");
  return user ? translate("{0} ＋ ユーザー辞書", name) : name;
}

type SectionProps = {status: DictionaryStatus; controls: Controls};

function SystemDictionary({status, controls, choice, setChoice}: SectionProps & {choice: string; setChoice: (value: string) => void}) {
  const selected = status.releases.find(release => release.id === choice);
  const download = selected && !selected.installed;
  return <div className="dictionary-system">
    <div className="dictionary-label">
      <label htmlFor="search-dictionary">{translate("日本語の解析辞書")}</label>
      <button type="button" disabled={controls.refreshing || controls.busy} onClick={controls.refresh}>
        <RefreshCw aria-hidden/>{translate(controls.refreshing ? "更新中…" : "一覧を更新")}
      </button>
    </div>
    <div className="dictionary-picker">
      <select id="search-dictionary" value={choice} disabled={controls.busy} onChange={event => setChoice(event.target.value)}>
        <option value="">{included()}</option>
        {choice && !selected && <option value={choice} disabled>{translate("辞書が見つかりません")}</option>}
        {status.releases.map(({id, version, installed, size}) => <option key={id} value={id} disabled={!compatible(version)}>
          NEologd {version} · {!compatible(version) ? translate("非対応") : installed ? translate("取得済み") : megabytes(size)}
        </option>)}
      </select>
      {choice !== (status.selected.system ?? "") && <button type="button" disabled={controls.busy || !!choice && !selected}
        onClick={() => void controls.change("select", choice || null)}>
        {download && <Download aria-hidden/>}{translate(download ? "取得して選択" : "この辞書を選択")}
      </button>}
    </div>
    {!controls.refreshing && status.cached && <small>{translate("オンラインの一覧を取得できないため、保存済みの候補を表示しています。")}</small>}
  </div>;
}

function UserDictionary({status, controls}: SectionProps) {
  const [clearing, setClearing] = useState(false);
  const dialog = useRef<HTMLDialogElement>(null);
  function confirm(clear: boolean) {
    if (!clear && !status.entries && !status.invalid) return void controls.change("import");
    setClearing(clear);
    dialog.current?.showModal();
  }
  return <div className="dictionary-user">
    <div className="dictionary-label">
      <h3>{translate("ユーザー辞書")} <span>{!status.invalid && translate("{0} 語", status.entries)}</span></h3>
      <button type="button" onClick={controls.reveal}><FolderOpen aria-hidden/>{translate("Finder で表示")}</button>
    </div>
    <div className="actions">
      <button type="button" disabled={controls.busy} onClick={() => confirm(false)}><Upload aria-hidden/>{translate("CSV を取り込む")}</button>
      {(status.invalid || status.entries > 0) && <button type="button" disabled={controls.busy} onClick={() => confirm(true)}>{translate("辞書を解除")}</button>}
    </div>
    <details><summary>{translate("ユーザー辞書の書き方")}</summary>
      <small>{translate("UTF-8、ヘッダーなし、10 MiB まで。1 行に「表層形,品詞,読み」または IPADIC 形式の 13 列を記入します。")}</small>
      <code>Databricks,カスタム名詞,データブリックス</code>
      <small>{translate("取り込み元の変更は同期されません。Finder から user-dict.csv を編集した後は、一覧を更新してください。")}</small>
    </details>
    <dialog ref={dialog} className="settings dictionary-confirm" aria-labelledby="confirm-dictionary">
      <h2 id="confirm-dictionary">{translate(clearing ? "ユーザー辞書を解除しますか？" : "ユーザー辞書を置き換えますか？")}</h2>
      <p>{translate(clearing ? "保存中の CSV を空にします。検索には再構築するまで今の辞書を使います。"
        : "選んだ CSV ですべての登録語を置き換えます。追加ではありません。")}</p>
      <div className="actions">
        <button type="button" autoFocus onClick={() => dialog.current?.close()}>{translate("キャンセル")}</button>
        <button type="button" className={clearing ? "remove-dictionary" : ""} onClick={() => {
          dialog.current?.close();
          void controls.change(clearing ? "clear" : "import");
        }}>{translate(clearing ? "解除する" : "CSV を選択")}</button>
      </div>
    </dialog>
  </div>;
}

function taskMessage(task: DictionaryTask, remaining: number) {
  switch (task.state) {
    case "cancelled": return translate("変更を中止しました。");
    case "changed": return translate("辞書が変更されました。内容を確認してもう一度お試しください。");
    case "invalid": return translate("ユーザー辞書の形式を確認してください。");
    case "failed": return translate("辞書を変更できませんでした。ファイルと接続を確認してください。検索には元の辞書を使います。");
    case "done": return task.operation === "rebuild" ? translate("全文検索を再構築しました。") : null;
    case "running":
      if (task.operation === "rebuild") return remaining ? translate("再構築中 · 残り {0} 件", remaining) : translate("辞書を準備しています…");
      if (task.total && task.received !== task.total) return translate("辞書を取得中 · {0} / {1}", megabytes(task.received ?? 0), megabytes(task.total));
      return translate("辞書を確認しています…");
  }
}

function IndexStatus({status, controls, choosing}: SectionProps & {choosing: boolean}) {
  const {active, selected, progress: {task, remaining, failed}} = status;
  const pending = active.system !== selected.system || active.user !== selected.user;
  const unsupported = (id: string | null) => id && !status.releases.some(item => item.id === id && item.installed && compatible(item.version));
  const warning = status.invalid ? translate("ユーザー辞書の形式を確認してください。")
    : unsupported(selected.system) ? translate("内蔵 IPADIC または対応する辞書を選択してください。")
    : status.progress.unavailable ? translate("使用中の辞書を読み込めません。辞書を選び直して再構築してください。")
    : failed ? translate("索引を作成できなかった項目が {0} 件あります。", failed) : null;
  const message = task && !(task.state === "done" && (pending || choosing || warning)) ? taskMessage(task, remaining) : null;
  const running = task?.state === "running";
  const error = warning || task && ["failed", "changed", "invalid"].includes(task.state);
  return <div className="dictionary-index" data-pending={pending || undefined}>
    <div aria-live="polite">
      {message && <span className={error ? "dictionary-error" : ""}>{message}</span>}
      {running && <progress aria-label={message ?? ""} max={task.total} value={task.received}/>}
      {!running && warning && warning !== message && <span className="dictionary-error">{warning}</span>}
      {!running && choosing && <span>{translate("辞書の選択を確定してから再構築してください。")}</span>}
      {!running && !warning && !choosing && (pending ? <span>{translate("再構築すると、変更した辞書がアプリと Local MCP の検索に反映されます。")}</span>
        : remaining ? <span>{translate("索引を更新中 · 残り {0} 件", remaining)}</span> : !message && <span><Check aria-hidden/>{translate("辞書は適用済みです。")}</span>)}
    </div>
    {running ? <button type="button" onClick={controls.cancel}><X aria-hidden/>{translate("中止")}</button>
      : <button className="rebuild-index" type="button" disabled={choosing || controls.busy || status.invalid || !!unsupported(selected.system)}
        onClick={() => void controls.change("rebuild")}>{translate("全文検索を再構築")}</button>}
  </div>;
}

function DictionaryEditor({status, controls}: SectionProps) {
  const [choice, setChoice] = useState(status.selected.system ?? "");
  return <>
    <div className="dictionary-current"><BookOpen aria-hidden/>{translate("使用中：{0}", activeName(status))}</div>
    <SystemDictionary status={status} controls={controls} choice={choice} setChoice={setChoice}/>
    <UserDictionary key={status.revision} status={status} controls={controls}/>
    <IndexStatus status={status} controls={controls} choosing={choice !== (status.selected.system ?? "")}/>
  </>;
}

export function SearchDictionaries({api, disabled}: Props) {
  const controls = useSearchDictionaries(api);
  const {status, error} = controls;
  return <fieldset className="details search-dictionaries" disabled={disabled}>
    <legend>{translate("検索辞書")}</legend>
    {error && <div className="dictionary-error actions" role="alert"><CircleAlert aria-hidden/>{translate("検索辞書を読み込めませんでした。")}
      <button type="button" onClick={controls.refresh}>{translate("再試行")}</button></div>}
    {!status && !error && <small>{translate("読み込み中…")}</small>}
    {status && <DictionaryEditor key={status.selected.system ?? "ipadic"} status={status} controls={controls}/>}
  </fieldset>;
}
