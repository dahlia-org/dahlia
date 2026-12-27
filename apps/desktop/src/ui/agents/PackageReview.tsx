import { Fragment, useEffect, useState } from "react";
import { ChevronLeft, ChevronRight, CircleAlert, FileText, Info, ShieldCheck } from "lucide-react";
import { AgentAvatar } from "./AgentAvatar";
import type { AgentPackageReview, UnsupportedPart } from "../../contract/agent-packages";
import type { AgentToolPolicy } from "../../contract/agent-tools";
import type { Client } from "../../contract/api";
import type { ScheduleDraft } from "../../contract/tasks";
import { translate, type Message } from "../language";
import { TemplateSchedules } from "./TemplateSchedules";
import { EditorDialog } from "../EditorDialog";
import { scheduleLabel } from "./schedule-options";
import "./package-review.css";

type Contents = {api:Client; review:AgentPackageReview};
type Props = Contents & {exporting:boolean; close:()=>void; saved:(id:string)=>void};

function FilePreview({api, review}: Contents) {
  const [path, setPath] = useState("SOUL.md");
  const [pages, setPages] = useState([0]);
  const [error, setError] = useState("");
  const [page, setPage] = useState<{text:string; next?:number} | null>();
  const offset = pages[pages.length - 1];
  useEffect(() => {
    let active = true;
    setError("");
    setPage(undefined);
    api.previewAgentFile({token:review.token, path, offset}).then(result => {
      if (active) setPage(result);
    }, reason => { if (active) setError(String(reason)); });
    return () => { active = false; };
  }, [api, review.token, path, offset]);
  return <section className="package-preview">
    <div className="package-path">
      <FileText/>
      <select aria-label={translate("ファイルを選択")} value={path} onChange={event => { setPath(event.target.value); setPages([0]); }}>
        {review.files.map(file => <option key={file.path} value={file.path}>{file.path} · {file.size.toLocaleString()} B</option>)}
      </select>
      <button type="button" className="quiet" aria-label={translate("前のページ")} disabled={pages.length === 1}
        onClick={() => setPages(pages.slice(0,-1))}><ChevronLeft/></button>
      <button type="button" className="quiet" aria-label={translate("次のページ")} disabled={!page?.next}
        onClick={() => { if (page?.next) setPages([...pages, page.next]); }}><ChevronRight/></button>
    </div>
    {error ? <p role="alert">{error}</p> : <pre key={`${path}:${offset}`} tabIndex={0}>{page === null ? translate("バイナリファイルです。")
      : page === undefined ? translate("読み込み中…") : page.text || translate("空のファイルです。")}</pre>}
  </section>;
}

export function PackagePolicy({skills, tools}: {skills:string[]; tools:AgentToolPolicy}) {
  const none = translate("指定なし");
  return <details className="package-policy">
    <summary><ShieldCheck/>{translate("同梱スキルとツール制限")}</summary>
    <dl>
      <dt>{translate("同梱スキル")}</dt><dd>{skills.join(", ") || none}</dd>
      <dt>{translate("許可リスト")}</dt><dd tabIndex={-1} data-setting="agent.allowedTools">{tools.allowed?.join(", ") ?? none}{tools.allowed?.length === 0 && translate("すべて禁止")}</dd>
      <dt>{translate("禁止")}</dt><dd tabIndex={-1} data-setting="agent.disallowedTools">{tools.denied.join(", ") || none}</dd>
      <dt>{translate("タスクで追加禁止")}</dt><dd>{tools.workers.denied.join(", ") || none}</dd>
    </dl>
    <small>{translate("同梱スキルはこの Bot の対話・タスクと、共有を許可した取り込みでモデルに送ります。許可リストより禁止が優先されます。")}</small>
  </details>;
}

const unsupportedLabels = {
  tool:"MCP ツール", event:"イベントの候補", schedule:"変換できない予定", timezone:"この Mac の時刻で実行する予定",
  results:"引き継がない結果の送り先", memory:"メモ", avatar:"アイコン", file:"ファイル", field:"未対応の項目", missing:"含まれていないファイル",
} as const satisfies Record<UnsupportedPart["part"],Message>;

function Unsupported({parts}: {parts:UnsupportedPart[]}) {
  const groups = Map.groupBy(parts, item => item.part);
  return <details className="package-policy">
    <summary><CircleAlert/>{translate("追加しない内容 · {0}", parts.length)}</summary>
    <dl>{Array.from(groups, ([part, items]) => <Fragment key={part}>
      <dt>{translate(unsupportedLabels[part])}</dt><dd>{items.map(item => item.name).join(", ")}</dd>
    </Fragment>)}</dl>
    <small>{translate("Dahlia では使わないため追加しません。接続や権限は自動で設定しません。必要な場合は作成後に設定してください。")}</small>
  </details>;
}

export function PackageReview({api, review, exporting, close, saved}: Props) {
  const [name, setName] = useState(review.name);
  const [selected, setSelected] = useState<ScheduleDraft[]>([]);
  const {token, skills, tools, commands, connectors, schedules} = review;
  const [files, showFiles] = useState(false);
  async function save() {
    if (exporting) {
      if (await api.exportAgentPackage({token})) close();
    } else saved(await api.importAgentPackage({token, name, selected:selected.map(item => schedules.indexOf(item))}));
  }
  return <EditorDialog title={exporting ? translate("パッケージの書き出し") : translate("パッケージの確認")}
    submit={exporting ? translate("保存先を選択…") : translate("停止状態で追加")} save={save} disabled={!name.trim()}
    close={close} dirty={name !== review.name || selected.length > 0}>
    <div className="package-identity"><AgentAvatar profile={review}/><div><b>{review.name}</b><small>v{review.version}</small><p>{review.summary}</p></div></div>
    <div className="agent-filters package-tabs">
      <button type="button" aria-pressed={!files} onClick={() => showFiles(false)}>{translate("概要と設定")}</button>
      <button type="button" aria-pressed={files} onClick={() => showFiles(true)}>{translate("ファイル · {0}", review.files.length)}</button>
    </div>
    {files ? <FilePreview api={api} review={review}/> : <>
      {!exporting && <label>{translate("Bot 名")}<input aria-label={translate("Bot 名")} value={name} required maxLength={80} onChange={event => setName(event.target.value)}/></label>}
      <p className="agent-sharing">{exporting ? translate("役割・スキル・予定・ビューに加え、取り込みの指示、チャンネル、ドメインも含みます。接続設定・送信者リスト・メモリー・会話・作業ファイル・履歴は除外します。共有前に各ファイルを確認してください。")
        : translate("信頼できる提供元のファイルだけを追加してください。取り込み時にコマンドの実行、サービスの接続、モデルへの送信は行いません。")}</p>
      {!!commands.length && <section className="package-commands"><b>{translate("アプリビューの起動コマンド")}</b>
        {commands.map((command, index) => <code key={index}>{command}</code>)}
      </section>}
      <PackagePolicy skills={skills} tools={tools}/>
      {!!review.unsupported.length && <Unsupported parts={review.unsupported}/>}
      {review.note && <details className="package-policy"><summary><Info/>{translate("提供元のメモ")}</summary><p className="package-note">{review.note}</p></details>}
      {!!connectors.length && <small>{translate("接続の候補：{0}", connectors.join("、"))}</small>}
      {!!review.intake?.length && <section className="package-policy">
        <b>{translate("取り込みの指示 · {0}",review.intake.length)}</b>
        <small>{translate("読み込み後に接続とモデルを選び、共有を許可するまで実行しません。")}</small>
        {review.intake.map(({name,minutes,instructions},index)=><details key={index}>
          <summary>{translate("{0}（{1}分ごと）",name,minutes)}</summary><p className="package-note">{instructions}</p>
        </details>)}
      </section>}
      {!!schedules.length && (exporting ? <details className="agent-skill-list"><summary>{translate("予定 · {0}", schedules.length)}</summary>
        {schedules.map((item, index) => <p key={index}><b>{scheduleLabel(item)}</b> · {item.prompt}</p>)}</details>
        : <TemplateSchedules options={schedules} selected={selected} change={setSelected}/>)}
    </>}
  </EditorDialog>;
}
