import { approvalModes, type ApprovalMode } from "../../contract/tool-review";
import type { Setting } from "./setting";

export type RuntimeSettings = {
  managedPi:boolean;
  pluginCount:()=>number;
  fileAccess:()=>{workingDirectory:boolean; additional:number};
  launch:()=>{customRegistry:boolean; variableCount:number}|undefined;
};

export function runtimeSettings(runtime:RuntimeSettings|undefined,approval:ApprovalMode|undefined):Setting[] {
  const files = runtime?.fileAccess();
  const launch = runtime?.launch();
  return [
    {id:"agents.workingDirectory",page:"chat",applies:"now",value:files?.workingDirectory,
      label:{ja:"作業フォルダを指定",en:"Chat working directory selected"},terms:"作業ディレクトリ working folder",
      reason:"Personal and meeting chats only. A selected folder does not grant access to an Agent or a worker."},
    {id:"agents.fileAccess",page:"chat",applies:"now",value:files?.additional,
      label:{ja:"ファイルへの追加の許可",en:"Additional file access permissions"},terms:"ファイルアクセス 許可数 folders directory locations",
      reason:"Count of additional locations, excluding the working folder. Inspect paths and permissions in the app."},
    {id:"agents.managedPi",page:"runtime",applies:"now",value:runtime?.managedPi,
      label:{ja:"Dahlia 管理の Pi",en:"Dahlia-managed Pi"},terms:"内蔵 Bun インストール managed runtime install",
      reason:"Runtime selection, not installation status. Check Providers for installation."},
    {id:"agents.plugins",page:"plugins",applies:"now",value:runtime?.pluginCount(),
      label:{ja:"チャットのプラグイン数",en:"Chat plugin count"},terms:"Pi スキル プロンプト パッケージ plugins skills prompts packages Web 検索 pi-web-access web search",
      reason:"Counts prompt and skill packages, including disabled ones. Web access is managed separately on the same page. Only the user can change plugins or web access."},
    {id:"agents.registry",page:"runtime",applies:"now",value:launch?.customRegistry,
      label:{ja:"Pi の npm レジストリを指定",en:"Custom Pi npm registry"},terms:"インストール 取得先 パッケージ install package",
      reason:"Indicates whether a custom registry is selected for the next installation. Edit only in the app."},
    {id:"agents.environment",page:"runtime",applies:"generation",value:launch?.variableCount,
      label:{ja:"Pi の環境変数の件数",en:"Pi environment variable count"},terms:"実行環境 起動時 runtime launch",
      reason:"Count only. Edit in the app. Changes apply to new Pi processes, not the installer."},
    {id:"workspace.processingLocation",scope:"workspace",page:"recording",applies:"recording",value:"local",
      label:{ja:"録音と文字起こしの処理場所",en:"Recording and transcription processing location"},terms:"この Mac 端末内 ローカル Apple Speech",
      reason:"Recording and transcription run on this Mac. AI actions such as summaries may send content to a selected provider."},
    {id:"agents.approvalMethod",page:"conversation",applies:"now",value:approval,options:approvalModes,
      label:{ja:"この会話の承認方法",en:"Current chat approval method"},terms:"常に確認 AI 審査 確認をスキップ full access ask review",
      reason:"Use the approval selector in this chat. Some actions always require confirmation."},
  ];
}
