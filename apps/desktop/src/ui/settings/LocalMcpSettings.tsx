import { useState } from "react";
import { BookOpen, ChevronRight, Eye, LockKeyhole, PencilLine } from "lucide-react";
import { mcpClients, type McpClient, type McpAccess } from "../../contract/mcp-registration";
import { allowsMcpWrites, mcpSkillNames, type McpSkillName } from "../../contract/mcp-skills";
import { translate, type Message } from "../language";
import { McpRegistration, type RegistrationClient } from "./McpRegistration";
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

function AccessScope({access}: {access: McpAccess}) {
  const skills = mcpSkillNames(access);
  if (access === "off") return <div className="mcp-off">
    <LockKeyhole aria-hidden="true"/>
    <small>{translate("オフでは会議もスキルも公開しません。登録内容をコピーしても、アクセスを許可して保存するまで接続できません。")}</small>
  </div>;
  return <div className="mcp-scope">
    <div><Eye aria-hidden="true"/><div><strong>{translate("読み取れる情報")}</strong>
      <small>{translate("会議名、説明、タグ、参加者、予定の招待者の名前とメールアドレス、プロジェクト名、要約、確定した文字起こし、表示中の画像と認識テキスト、Canvas")}</small>
    </div></div>
    {allowsMcpWrites(access) && <div><PencilLine aria-hidden="true"/><div>
      <strong>{translate("書き込みを許可したクライアントのみ")}</strong>
      <small>{access === "organize" ? translate("要約・Canvas の更新に加え、プロジェクトの作成、名前と AI への指示の読み書き、会議の所属変更ができます。")
        : translate("要約と Canvas を作成・更新できます。プロジェクトや会議の所属は変更できません。")}</small>
      <small>{translate("要約の訂正時に、会議名と説明の変更、タグの追加もできます。")}</small>
    </div></div>}
    <div><LockKeyhole aria-hidden="true"/><div><strong>{translate("公開しない情報")}</strong>
      <small>{translate("メモ、音声、未確定の字幕、非表示画像、ゴミ箱、チャット履歴、認証情報")}</small>
    </div></div>
    <details>
      <summary><BookOpen aria-hidden="true"/>{translate("配信するスキル（{0} 件）",skills.length)}<ChevronRight aria-hidden="true"/></summary>
      <small>{translate("外部 AI が参照できる操作ガイドです。自作スキルは含みません。")}</small>
      <dl>{skills.map(name => <div key={name}><dt><code>{name}</code></dt><dd>{translate(skillTopics[name])}</dd></div>)}</dl>
    </details>
  </div>;
}

type Props = {
  api: RegistrationClient;
  access: McpAccess;
  saved: McpAccess;
  update: (access: McpAccess) => void;
  disabled: boolean;
};

export function LocalMcpSettings({api, access, saved, update, disabled}: Props) {
  const [client, setClient] = useState<McpClient>("mcp.json");
  return <fieldset disabled={disabled} className="details local-mcp">
    <legend>{translate("外部 AI · Local MCP")}</legend>
    <div>
      <label>{translate("この Mac からのアクセス")}
        <select value={access} onChange={event => update(event.target.value as McpAccess)}>
          {Object.entries(accessNames).map(([value,label]) => <option key={value} value={value}>{translate(label)}</option>)}
        </select>
      </label>
      <small className="mcp-access-note" aria-live="polite">{access !== saved &&
        translate("現在は「{0}」です。変更は設定の保存後に反映されます。",translate(accessNames[saved]))}</small>
      <small>{translate("許可すると、起動中はこの Mac の同じユーザーで動くアプリからアクセスできます。登録先だけに限定されません。")}</small>
    </div>
    <AccessScope access={access}/>
    <div className="mcp-registration">
      <label>{translate("登録先")}<select value={client} onChange={event=>setClient(event.target.value as McpClient)}>
        {mcpClients.map(name=><option key={name}>{name}</option>)}
      </select></label>
      <McpRegistration key={`${client}:${access}`} api={api} client={client} write={allowsMcpWrites(access)}/>
    </div>
    <details className="mcp-revoke"><summary>{translate("接続の変更・解除")}</summary>
      <small>{translate("「オフ」を保存すると接続を切断します。個別に解除するには登録先で dahliaBun を削除してください。書き込みを追加する場合は設定を保存し、登録し直してください。")}</small>
    </details>
  </fieldset>;
}
