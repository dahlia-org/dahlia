import type { OperationFields, OperationStatus } from "../../contract/chat-work";
import { translate, type Message } from "../language-core";

const operations:Record<string,Message>={
  list_mcp_resources:"MCP の資料を一覧表示",read_mcp_resource:"MCP の資料を参照",
  list_mcp_events:"購読できるイベントを確認",subscribe_mcp_events:"イベントの購読を開始",
  read_mcp_events:"新しいイベントを確認",unsubscribe_mcp_events:"イベントの購読を停止",
  mcp__dahlia_web_access__web_search:"Web を検索",mcp__dahlia_web_access__source_check:"出典を確認",
  mcp__dahlia_web_access__fetch_content:"Web ページを読み取る",mcp__dahlia_web_access__get_search_content:"取得済みの結果を確認",
  file_list:"ファイルの一覧を共有",file_read:"文書の内容を共有",file_create:"文書を新規作成",file_edit:"文書を編集",
  dahlia_guide:"ガイドを参照",query_meetings:"会議を検索",query_projects:"プロジェクト一覧を確認",
  get_project:"プロジェクトを確認",create_project:"プロジェクトを作成",update_project:"プロジェクトを変更",
  set_meeting_project_assignment:"会議の所属を変更",remove_meeting_project_assignment:"プロジェクトから外す",
  get_meetings:"会議の内容を確認",get_meeting_transcript:"文字起こしを確認",
  get_meeting_canvas:"キャンバスを確認",update_meeting_canvas:"キャンバスを更新",
  thread_list:"会話の一覧を確認",thread_search:"会話を検索",thread_read:"会話を参照",thread_update:"会話名を変更",
  thread_launch:"新しい会話で開始",thread_send:"依頼を送信",thread_wait:"回答を待機",thread_interrupt:"依頼を中止",
  delegate_task:"ヘルパーに依頼",task_status:"依頼の進捗を確認",task_cancel:"依頼を中止",task_finish:"完了にする",
  settings_search:"設定を検索",settings_open:"設定を開く",settings_set:"設定を変更",
  calendar_event_list:"予定の一覧を確認",calendar_event_get:"予定の詳細を確認",calendar_freebusy_query:"空き時間を確認",
  calendar_event_create:"予定を作成",calendar_event_update:"カレンダーの予定を変更",calendar_event_delete:"カレンダーの予定を削除",
  calendar_event_respond:"出欠を回答",schedule:"オートメーションを管理",remind:"リマインダーを管理",review_list:"継続リストを確認・編集",
  soul_write:"役割を更新",inbox_read:"受信箱を確認",event_close:"イベントを対応済みにする",item_create:"受信箱に追加",
};
const statuses:Record<OperationStatus,Message>={
  running:"実行中",completed:"完了",declined:"見送り",failed:"失敗",interrupted:"実行を中断",
};
const fields:Record<string,Message>={
  topic:"トピック",mode:"実行方法",limit:"取得上限",changes:"変更件数",meetings:"会議数",threads:"会話数",messages:"発言数",
  tasks:"タスク数",events:"イベント数",settings:"設定数",applied:"適用件数",conflicts:"競合件数",items:"件数",lines:"行数",
  cancelled:"中止件数",delivery:"配達状況",status:"依頼の状態",
};
const values:Record<string,Message>={
  recording:"録音",summaries:"要約",conversations:"会話と Bot",access:"アクセス権とバックアップ",async:"非同期",wait:"回答を待機",
  auto:"自動",steer:"追加指示",queue:"待機列",pending:"待機中",queued:"待機中",running:"実行中",completed:"完了",failed:"失敗",
  cancelled:"中止",interrupted:"実行を中断",waitingForUser:"確認待ち",done:"完了",dismissed:"見送り済み",steered:"追加指示を配達",duplicate:"配達済み",
};

export function operationName(name:string) {
  return Object.hasOwn(operations,name) ? translate(operations[name]) : name;
}

export function operationStatus(status:OperationStatus) {
  return translate(statuses[status]);
}

export function operationFields(data:OperationFields) {
  return Object.entries(data).map(([key,value])=>{
    if (key==="truncated") return translate("一部のみ取得");
    const label=Object.hasOwn(fields,key) ? translate(fields[key]) : key;
    const text=typeof value==="string" && Object.hasOwn(values,value) ? translate(values[value]) : String(value);
    return translate("{0}：{1}",label,text);
  }).join(" · ");
}
