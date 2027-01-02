import { createEffect, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { Check, Copy, BookOpen, ChevronRight, Eye, LockKeyhole, PencilLine } from "@lucide/solid";
import { mcpClients, type McpClient, type McpAccess } from "../../contract/mcp-registration";
import { allowsMcpWrites, mcpSkillNames, type McpSkillName } from "../../contract/mcp-skills";
import { requestError, type Message } from "../language-core";
import { createTranslator } from "../language";
import type { McpConfigRequest } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import "./local-mcp.css";

const accessNames = {
  off: "オフ", read: "読み取りのみ", write: "読み取りと要約・Canvas の更新", organize: "要約・Canvas とプロジェクトの編集",
} satisfies Record<McpAccess, Message>;

const skillTopics = {
  "dahlia-guide": "アプリの使い方と設定",
  "meeting-live-follow": "確定した発話のライブ購読",
  "meeting-reviewer": "会議の振り返り",
  "meeting-search": "会議や画像の検索",
  "projects-optimizer": "プロジェクトの整理案",
  "meeting-canvas": "Canvas の作成・更新",
  "summary-editor": "要約の確認・訂正",
} satisfies Record<McpSkillName, Message>;

function AccessScope(props: {access: McpAccess}) {
  const translate=createTranslator();
  const skills=()=>mcpSkillNames(props.access);
  return <Show when={props.access!=="off"} fallback={ <div class="mcp-off">
    <LockKeyhole aria-hidden="true"/>
    <small>{translate("オフでは会議もスキルも公開しません。登録内容をコピーしても、アクセスを許可するまで接続できません。")}</small>
  </div>}>
  <div class="mcp-scope">
    <div><Eye aria-hidden="true"/><div><strong>{translate("読み取れる情報")}</strong>
      <small>{translate("会議名、説明、タグ、参加者、予定の招待者の名前とメールアドレス、プロジェクト名、要約、確定した文字起こし、表示中の画像と認識テキスト、Canvas")}</small>
    </div></div>
    {allowsMcpWrites(props.access) && <div><PencilLine aria-hidden="true"/><div>
      <strong>{translate("書き込みを許可したクライアントのみ")}</strong>
      <small>{props.access === "organize" ? translate("要約・Canvas の更新に加え、プロジェクトの作成、名前と AI への指示の読み書き、会議の所属変更ができます。")
        : translate("要約と Canvas を作成・更新できます。プロジェクトや会議の所属は変更できません。")}</small>
      <small>{translate("要約の訂正時に、会議名と説明の変更、タグの追加もできます。")}</small>
    </div></div>}
    <div><LockKeyhole aria-hidden="true"/><div><strong>{translate("公開しない情報")}</strong>
      <small>{translate("メモ、音声、未確定の字幕、非表示画像、ゴミ箱、チャット履歴、認証情報")}</small>
    </div></div>
    <details>
      <summary><BookOpen aria-hidden="true"/>{translate("配信するスキル（{0} 件）",skills().length)}<ChevronRight aria-hidden="true"/></summary>
      <small>{translate("外部 AI が参照できる操作ガイドです。自作スキルは含みません。")}</small>
      <dl><For each={skills()}>{name => <div><dt><code>{name}</code></dt><dd>{translate(skillTopics[name])}</dd></div>}</For></dl>
    </details>
  </div></Show>;
}

type Props = {
  api: RequestClient<McpConfigRequest>;
  savedAccess: McpAccess;
  access: McpAccess;
  update: (access: McpAccess) => void;
  disabled: boolean;
};

export function LocalMcpSettings(props: Props) {
  const translate=createTranslator();
  const [client, setClient] = createSignal<McpClient>("mcp.json");
  return <fieldset disabled={props.disabled} class="details local-mcp">
    <legend>{translate("外部 AI · Local MCP")}</legend>
    <div>
      <label>{translate("この Mac からのアクセス")}
        <select value={props.access} onChange={event => props.update(event.currentTarget.value as McpAccess)}>
          {Object.entries(accessNames).map(([value,label]) => <option value={value}>{translate(label)}</option>)}
        </select>
      </label>
      <small>{translate("許可すると、起動中はこの Mac の同じユーザーで動くアプリからアクセスできます。登録先だけに限定されません。")}</small>
    </div>
    {props.access!==props.savedAccess && <small role="status">{translate("保存済みのアクセスは「{0}」です。変更は保存後に反映されます。",translate(accessNames[props.savedAccess]))}</small>}
    <AccessScope access={props.savedAccess}/>
    <div class="mcp-registration">
      <label>{translate("登録先")}<select value={client()} onChange={event=>setClient(event.currentTarget.value as McpClient)}>
        {mcpClients.map(name=><option value={name}>{name}</option>)}
      </select></label>
      <Show when={client()+":"+props.savedAccess} keyed>{_key=>
        <McpRegistration api={props.api} client={client()} write={allowsMcpWrites(props.savedAccess)}/>}
      </Show>
    </div>
    <details class="mcp-revoke"><summary>{translate("接続の変更・解除")}</summary>
      <small>{translate("「オフ」を選ぶと接続を切断します。個別に解除するには登録先で dahliaBun を削除してください。書き込みを追加した場合は登録し直してください。")}</small>
    </details>
  </fieldset>;
}

function McpRegistration(props:{api:Props["api"];client:McpClient;write:boolean}) {
  const {api,client,write}=untrack(()=>({...props}));
  const t=createTranslator();
  const [config,setConfig]=createSignal<McpConfigRequest["mcpConfig"]["response"]>();
  const [error,fail]=createSignal("");
  const [copy,state]=createSignal<"idle"|"busy"|"done">("idle");
  let active=true;
  async function load(copy=false) {
    fail("");
    state(copy ? "busy" : "idle");
    try {
      const result=await api.mcpConfig({client,write,copy});
      if (active) {setConfig(result);state(copy ? "done" : "idle");}
    } catch (reason) {
      if (active) {fail(requestError(reason));state("idle");}
    }
  }
  createEffect(()=>true,()=>{void load();});
  onCleanup(()=>{active=false;});
  return <>
    <button type="button" disabled={!config() || copy()==="busy"} onClick={()=>load(true)} aria-live="polite">
      {copy()==="done" ? <><Check/>{t("コピーしました")}</> : <><Copy/>{t("コピー")}</>}
    </button>
    <Show when={config()}>{value=><textarea aria-label={t("MCP クライアント設定")} readonly spellcheck={false}
      rows={client==="mcp.json" ? 6 : 4} value={value().registration}/>}</Show>
    <Show when={error() || config()?.error}>{message=><small role="alert">{message()}
      <Show when={!config()}><button type="button" onClick={()=>load()}>{t("再試行")}</button></Show>
    </small>}</Show>
    <small>{client==="mcp.json" ? t("信頼するクライアントの MCP 設定に追加してください。")
      : t("ターミナルでコマンドを実行し、クライアントを再起動してください。")}</small>
  </>;
}
