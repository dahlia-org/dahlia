import { ChevronLeft, ChevronRight, CircleAlert, FileText, Info, ShieldCheck } from "@lucide/solid";
import { createEffect, createSignal, onCleanup, Show } from "solid-js";
import type { AgentPackageReview, UnsupportedPart } from "../../contract/agent-packages";
import type { Client } from "../../contract/api";
import type { ScheduleDraft } from "../../contract/tasks";
import { EditorDialog } from "../EditorDialog";
import { requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { AgentAvatar } from "./AgentAvatar";
import { sharingScope } from "./schedule-options";
import { packageScheduleLabel } from "./trigger-labels";
import { unsupportedLabels } from "./unsupported-labels";
import "./package-review.css";

export type PackageAPI=Pick<Client,"reviewAgentPackage"|"discardAgentPackage"|"previewAgentFile"|"importAgentPackage"|"exportAgentPackage">;

export function createPackageReview(api:PackageAPI,agent?:string) {
  const language=createLanguage();
  const [review,show]=createSignal<AgentPackageReview>();
  const [loading,busy]=createSignal<"url"|"local">();
  const [error,fail]=createSignal("");
  let pending:string|symbol|undefined,token:string|undefined;
  function release() {
    const input=typeof pending==="string" ? {requestId:pending} : token ? {token}:undefined;
    pending=token=undefined;
    if (input) void api.discardAgentPackage(input).catch(()=>{});
  }
  onCleanup(release);
  async function prepare(url?:string) {
    if (pending || token) return;
    const request=url===undefined ? Symbol() : crypto.randomUUID();
    pending=request;
    busy(url===undefined ? "local":"url");fail("");
    try {
      const result=await api.reviewAgentPackage({language:language(),agent,url,requestId:typeof request==="string" ? request:undefined});
      if (request!==pending) {
        if (result) await api.discardAgentPackage({token:result.token});
      } else if (result) {
        token=result.token;show(result);
      }
    } catch (reason) {
      if (pending===request) fail(requestError(reason));
    } finally {
      if (pending===request) {pending=undefined;busy(undefined);}
    }
  }
  function close(consumed=false) {
    if (consumed) token=undefined;
    release();show(undefined);
  }
  return {prepare,review,loading,error,close};
}

function FilePreview(props:{api:PackageAPI;review:AgentPackageReview}) {
  const t=createTranslator();
  const {api,review}=props;
  const [path,select]=createSignal(review.files.find(item=>item.path==="SOUL.md")?.path ?? review.files[0]?.path);
  const [pages,turn]=createSignal([0]);
  const [error,fail]=createSignal("");
  const [page,show]=createSignal<Awaited<ReturnType<PackageAPI["previewAgentFile"]>>>();
  createEffect(()=>({path:path(),offset:pages().at(-1)!}),input=>{
    let active=true;
    fail("");show(undefined);
    void api.previewAgentFile({token:review.token,...input}).then(value=>{if (active) show(value);},
      reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;};
  });
  return <section class="package-preview">
    <div class="package-path">
      <FileText/>
      <select aria-label={t("ファイルを選択")} value={path()} onChange={event=>{select(event.currentTarget.value);turn([0]);}}>
        {review.files.map(file=><option value={file.path} selected={file.path===path()}>{file.path} · {file.size.toLocaleString()} B</option>)}
      </select>
      <button type="button" class="quiet" aria-label={t("前のページ")} disabled={pages().length===1}
        onClick={()=>turn(pages().slice(0,-1))}><ChevronLeft/></button>
      <button type="button" class="quiet" aria-label={t("次のページ")} disabled={!page()?.next}
        onClick={()=>{const next=page()?.next;if (next) turn([...pages(),next]);}}><ChevronRight/></button>
    </div>
    <Show when={!error()} fallback={<p role="alert">{error()}</p>}>
      <Show when={page()!==undefined} fallback={<pre>{t("読み込み中…")}</pre>}>
        <pre tabindex={0}>{page()===null ? t("バイナリファイルです。") : page()?.text || t("空のファイルです。")}</pre>
      </Show>
    </Show>
  </section>;
}

export function TemplateSchedules(props:{options:ScheduleDraft[];selected:ScheduleDraft[];change:(items:ScheduleDraft[])=>void}) {
  const t=createTranslator(),language=createLanguage();
  return <section class="template-schedules">
    <small>{t("選んだオートメーションだけを追加します。Bot の自動実行を有効にするまで動きません。")}</small>
    {props.options.map(item=><label>
      <input type="checkbox" checked={props.selected.includes(item)} onChange={event=>props.change(event.currentTarget.checked
        ? [...props.selected,item] : props.selected.filter(value=>value!==item))}/>
      <span><b>{(language(),packageScheduleLabel(item))}</b><span>{item.prompt}</span><small>{(language(),sharingScope(item.trigger,item.calendar))}</small>
        {item.trigger==="preparation" && <small>{t("カレンダーを有効にすると、表示対象の会議を開始24時間前から確認します。終日・不在・辞退は除きます。")}</small>}
      </span>
    </label>)}
  </section>;
}

export function PackagePolicy({skills, tools}: Pick<AgentPackageReview,"skills"|"tools">) {
  const t=createTranslator();
  return <details class="package-policy">
    <summary><ShieldCheck/>{t("同梱スキルとツール制限")}</summary>
    <dl>
      <dt>{t("同梱スキル")}</dt><dd>{skills.join(", ") || t("指定なし")}</dd>
      <dt>{t("許可リスト")}</dt><dd tabindex={-1} data-setting="agent.allowedTools">{tools.allowed?.join(", ") ?? t("指定なし")}{tools.allowed?.length === 0 && t("すべて禁止")}</dd>
      <dt>{t("禁止")}</dt><dd tabindex={-1} data-setting="agent.disallowedTools">{tools.denied.join(", ") || t("指定なし")}</dd>
      <dt>{t("タスクで追加禁止")}</dt><dd>{tools.workers.denied.join(", ") || t("指定なし")}</dd>
    </dl>
    <small>{t("同梱スキルはこの Bot の対話と通常のタスクで使います。取り込みには渡しません。許可リストより禁止が優先されます。")}</small>
  </details>;
}

function Unsupported({parts}: {parts:UnsupportedPart[]}) {
  const t=createTranslator();
  const groups = Map.groupBy(parts, item => item.part);
  return <details class="package-policy">
    <summary><CircleAlert/>{t("追加しない内容 · {0}", parts.length)}</summary>
    <dl>{Array.from(groups, ([part, items]) => <>
      <dt>{t(unsupportedLabels[part])}</dt><dd>{items.map(item => item.name).join(", ")}</dd>
    </>)}</dl>
    <small>{t("Dahlia では使わないため追加しません。接続や権限は自動で設定しません。必要な場合は作成後に設定してください。")}</small>
  </details>;
}

type Props={api:PackageAPI;review:AgentPackageReview;close:(consumed?:boolean)=>void;saved?:(id:string)=>void};

export function PackageReview(props:Props) {
  const {api,review,close,saved}=props;
  const exporting=!saved;
  const t=createTranslator(),language=createLanguage();
  const [name,setName]=createSignal(review.name);
  const [selected,setSelected]=createSignal<ScheduleDraft[]>([]);
  const {token,skills,tools,commands,connectors,schedules}=review;
  const [files,showFiles]=createSignal(false);
  async function save() {
    if (!saved) {
      if (await api.exportAgentPackage({token})) close(true);
      return;
    }
    const id=await api.importAgentPackage({token,name:name(),selected:selected().map(item=>schedules.indexOf(item))});
    close(true);
    saved(id);
  }
  return <EditorDialog title={exporting ? t("パッケージの書き出し") : t("パッケージの確認")}
    submit={exporting ? t("保存先を選択…") : t("停止状態で追加")} save={save} disabled={!name().trim()}
    close={()=>close()} dirty={name()!==review.name || selected().length>0}>
    <div class="package-identity"><AgentAvatar agent={{...review,id:""}}/><div><b>{review.name}</b><small>v{review.version}</small><p>{review.summary}</p></div></div>
    <div class="agent-filters package-tabs">
      <button type="button" aria-pressed={!files() ? "true":"false"} onClick={() => showFiles(false)}>{t("概要と設定")}</button>
      <button type="button" aria-pressed={files() ? "true":"false"} onClick={() => showFiles(true)}>{t("ファイル · {0}", review.files.length)}</button>
    </div>
    {files() ? <FilePreview api={api} review={review}/> : <>
      {!exporting && <label>{t("Bot 名")}<input aria-label={t("Bot 名")} value={name()} required maxlength={80} onInput={event=>setName(event.currentTarget.value)}/></label>}
      <p class="agent-sharing">{exporting ? t("役割・スキル・オートメーション・ビューに加え、取り込みの条件と一致後の指示も含みます。接続設定・選択式の送信者条件とリスト・メモリー・会話・作業ファイル・履歴は除外します。自由記述に含まれる名前やメールアドレスはそのまま書き出されます。共有前に各ファイルを確認してください。")
        : t("信頼できる提供元のファイルだけを追加してください。取り込み時にコマンドの実行、サービスの接続、モデルへの送信は行いません。")}</p>
      {exporting && schedules.some(item=>item.calendar?.conditions?.length) &&
        <small>{t("カレンダーの条件に入力した会議名や参加者の名前・メールアドレスも書き出されます。")}</small>}
      {!!commands.length && <section class="package-commands"><b>{t("アプリビューの起動コマンド")}</b>
        {commands.map(command => <code>{command}</code>)}
      </section>}
      <PackagePolicy skills={skills} tools={tools}/>
      {!!review.unsupported.length && <Unsupported parts={review.unsupported}/>}
      {review.note && <details class="package-policy"><summary><Info/>{t("提供元のメモ")}</summary><p class="package-note">{review.note}</p></details>}
      {!!connectors.length && <small>{t("接続の候補：{0}", connectors.join("、"))}</small>}
      {!!review.intake?.length && <section class="package-policy">
        <b>{t("取り込みの指示 · {0}",review.intake.length)}</b>
        <small>{t("読み込み後に接続を割り当て、取り込み元を再開するまで実行しません。")}</small>
        {review.intake.map(({name,minutes,instructions})=><details>
          <summary>{t("{0}（{1}分ごと）",name,minutes)}</summary><p class="package-note">{instructions}</p>
        </details>)}
      </section>}
      {!!schedules.length && (exporting ? <details class="agent-skill-list"><summary>{t("オートメーション · {0}", schedules.length)}</summary>
        {schedules.map(item => <p><b>{(language(),packageScheduleLabel(item))}</b> · {item.prompt}</p>)}</details>
        : <TemplateSchedules options={schedules} selected={selected()} change={setSelected}/>)}
    </>}
  </EditorDialog>;
}
