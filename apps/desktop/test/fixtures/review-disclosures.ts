import type { ToolReview } from "../../src/contract/tool-review";

// Text and approval gates captured from the original Japanese confirmation dialogs.
export function reviewDisclosures(available:boolean) {
  const model=available ? "Dahlia / team.cloud.databricks.com / system.ai.next":"利用不可";
  const time=new Intl.DateTimeFormat("ja",{dateStyle:"medium",timeStyle:"short"});
  const event=new Intl.DateTimeFormat("ja",{year:"numeric",month:"short",day:"numeric",hour:"numeric",minute:"2-digit",timeZoneName:"shortOffset"});
  const zone=time.resolvedOptions().timeZone;
  return {
    external:{label:"外部ツールの実行確認",
      text:`この内容を送信して実行しますか？AI 審査を利用できません。今回の操作を確認してください。実行するツールwrite外部の送信先docsPi / example.invalid引数JSON{"content":"<b>plain</b>"}ほかに確認待ち 2 件拒否今回のみ許可`},
    mcpPage:{label:"ブラウザでの操作は完了しましたか？",
      text:`ブラウザでの操作は完了しましたか？移動先example.invalidリクエスト元docsexample.invalidhttps://example.invalid/docsサービスからのメッセージfinish完了した場合のみ、同じリクエストをもう一度送ります。キャンセル完了して再送`},
    web:{label:"Web を検索",
      text:`Web を検索検索サービスに次の内容を送り、結果を AI に共有します。public query拒否今回のみ許可`},
    settings:{label:"設定の変更を確認",requiresModel:true,
      text:`設定の変更を確認モデル次の生成からPi/old${model}拒否変更を保存`},
    file:{label:"文書の上書きを確認",danger:true,
      text:`文書の上書きを確認notes.md変更範囲は 1 か所です。この Mac の文書を上書きします。−変更前 · 1 行目old+変更後 · 1 行目new保存する全文を確認new\nsame\n元の全文を確認old\nsame\n拒否上書き保存`},
    project:{label:"プロジェクトを変更",
      text:`プロジェクトを変更変更前projectプロジェクトの説明old変更後nextプロジェクトの説明newこの指示は、所属するすべての会議の要約やチャットに使われます。拒否変更を保存`},
    schedule:{label:"オートメーションを作成",requiresModel:true,
      text:`オートメーションを作成Assistant毎日 · 09:00モデル：${model}CheckMac の現地時刻（${zone}）に合わせます。移動しても同じ日には繰り返しません。Bot のホームチャットで実行します。新着の確認には Slack または Gmail を選んでください。拒否オートメーションを作成`},
    schedules:{label:"オートメーションをモデルに共有",
      text:`オートメーションをモデルに共有Assistantオートメーションはありません拒否今回だけ共有`},
    reminders:{label:"リマインダーを追加",
      text:`リマインダーを追加Assistant${time.format(1000)}check agenda指定した日時に一度だけ、Bot のホームチャットで実行します。アプリの終了中や自動実行の停止中は再開まで待ちます。拒否リマインダーを追加`},
    calendar:{label:"予定が入っている時間だけを共有",
      text:`予定が入っている時間だけを共有Mac のカレンダーfixture${time.formatRange(1000,5000)}1 区間件名や参加者は送りません。終日・辞退・空きの予定は除きます。${time.formatRange(2000,3000)}拒否今回だけ共有`},
    calendarEdit:{label:"新しい予定を確認",
      text:`新しい予定を確認calendar件名demo日時${event.format(1000)} → ${event.format(3000)}Mac の現地時刻：${zone}この操作でモデルに返すのは、操作の種類と成否だけです。拒否予定を作成`},
    workers:{label:"タスクを依頼",requiresModel:true,
      text:`タスクを依頼Assistant提案モデル${model}Reviewこの依頼を別のタスクとして実行します。会話履歴・会議検索・メモリーは渡しません。拒否タスクを依頼`},
    threads:{label:"新しい会話で開始",requiresModel:true,
      text:`新しい会話で開始thread依頼先 · ${model}task新しい個人チャットに依頼文だけを送ります。結果は自動で戻りません。依頼先がほかの会話を参照するときは毎回確認します。編集や再依頼はできません。拒否新しい会話で開始`},
    delegation:{label:"ヘルパーに依頼",requiresModel:true,
      text:`ヘルパーに依頼helper依頼先 · ${model}helpこの依頼文だけを送ります。会話履歴・添付ファイル・ツールは渡しません。結果の先頭 2000 文字までを ${model} に自動で返します。拒否ヘルパーに依頼`},
    inbox:{label:"イベントを閉じる",danger:true,
      text:`イベントを閉じるAssistantイベントを対応済みにします。回答や提案、関連するタスクは変更しません。拒否イベントを閉じる`},
    checklist:{label:"継続リストをモデルに共有",
      text:`継続リストをモデルに共有Assistantitem拒否今回だけ共有`},
    soul:{label:"Bot の役割を変更",
      text:`Bot の役割を変更Assistant変更前old保存する内容new次の会話と自動実行から、この役割を使います。拒否変更を保存`},
  } satisfies Record<Exclude<ToolReview["kind"],"workerWait">,{label:string;text:string;requiresModel?:boolean;danger?:boolean}>;
}
