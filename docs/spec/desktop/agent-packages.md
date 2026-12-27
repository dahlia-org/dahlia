# Agent パッケージ

macOS の同梱テンプレートと外部の定義は同じ形式を使う。定義から Agent を作成し、以後の指示・専用スキル・View はそのホームのコピーを使う。カタログの変更で既存 Agent を自動更新しない。

## 形式と所有権

編集・Git 管理用のフォルダは `agent.json`、`SOUL.md`、`skills/<名前>/`、`views/` を持つ。単一パッケージは標準の `.tar.gz` で、同じファイル構成をルートに置く。フォルダを1階層含む tar.gz も取り込める。定義ファイル名は `agent.json` だけを受け付ける（Electrobun 版は[後述](#electrobun-版dahlia-bots)）。Finder が付与する `__MACOSX/`・`.DS_Store`・`._*` は読み飛ばす。

manifest の `schemaVersion` は 2。トップレベルは `id`・`version`・`identity`・`connectors`・`tools`・`skills`・`automation`・`views` とする。

| グループ | フィールド |
| --- | --- |
| `identity` | `name`・`summary`・`avatar`・`color` |
| `tools` | 任意の `allowed`、`denied`、`workers.denied` |
| `automation` | `sources`・`schedules` |

翻訳可能な文は `en` と任意の `ja` を持つ。`tools.allowed` 以外の配列は空でも省略しない。Workspace の選択は任意で、パッケージは選択を必須にできない。定義の読み書きは schema 2 のみとする。

- connector は `id`、`name`、`kind`（`meetings`・`calendar`・`mcp`・`webSearch`）、`required`、`purpose` を持つ。想定する利用目的であり、アクセスの許可ではない。表示だけなら `"connectors": ["slack", "gmail"]` と書ける。文字列は同じ `id`・`name` の必須 MCP connector として扱い、オブジェクトでも `name`・`kind`・`required`・`purpose` を省略できる。
- source は `id`、`name`、`kind`（`meeting`・`calendar`・`mcp`）、`instructions`、`intervalMinutes`、`service`、`options` と、任意の `connector`・`leadHours`・`dailyAt` を持つ。MCP は同じ manifest の MCP connector を参照する。ローカルの接続 ID やカーソルを配布しない。
- schedule は `id`、`name`、`schedule`、`prompt` を持つ。形式・長さは既存タイマーの制約を使う。
- view は翻訳オブジェクトの `name` と一意なホーム相対の `path` と、任意の `command`・`preview` を持つ。`path` をビューの識別子にする。`work/` の成果物は配布せず、登録だけを引き継ぐ。アプリだけが `command` を持ち、`path` は `views/` 内のプロジェクトを指す。

`tools.allowed` と `tools.denied` は Pi のツール名の配列で、`*` は任意の文字列に一致する。Agent 本体、そのヘルパー、Task とその子、MCP ソースの取り込みに適用する。`tools.allowed` の省略・null は既存 profile のツールを維持し、`[]` は全ツールを禁止する。`tools.denied` は常に優先し、ワーカーには既存の `tools.workers.denied` も加わる。各配列は256件まで、各パターンは空白・制御文字を含まない1〜256 UTF-8 bytes。profile・Workspace・既存承認の制限を広げない。制限付き Agent からの `thread_send` は自身のヘルパーと Task だけに限定する。ワーカーから制限のないスレッドを操作できない規約は維持する。ツール名の制限であり、許可された `bash` のコマンド内容を制限する設定ではない。

```json
{
  "connectors": ["slack", "gmail"],
  "tools": {
    "allowed": ["read", "ls", "thread_*", "delegate_task", "mcp__*"],
    "denied": ["mcp__slack__post_*", "mcp__gmail__send_*"],
    "workers": { "denied": [] }
  }
}
```

上記は定義の抜粋。ツール名はこの Mac に登録された実際の名前に合わせる。配布とホームの `agent.json` は同じスキーマを使い、`id` はどちらも定義 ID とする。パッケージのない Agent は実体から導いた安定した定義 ID を使い、書き出すたびに変えない。実体 ID・接続の割り当て・ホームのフォルダ識別情報は DB のみに保持する。削除やホームの移動はフォルダ識別情報と定義 ID を確認する。フォルダが差し替えられた場合は起動・削除を停止し、他のホームとして採用しない。ホームの `agent.json` にも想定コネクタ、スキル、ソース・スケジュールの定義、ツール制限をアプリが書き出す。`views` と未知のフィールドは編集を保持する。翻訳付きの名前は取り込み・表示名の編集・書き出しで保持する。それ以外は DB 内の設定の参照用コピーであり、ファイル編集では実行権限を変えない。変更した配布定義から新しい Agent を作成して適用する。既存 Agent のワーカー専用禁止設定は従来の設定画面で変更でき、共通の禁止を解除できない。

参照実装となる同梱定義は `apps/macos/Sources/DahliaFoundation/AgentDefinitions/` に置く。Account Analyst の分析結果は引き続き `work/Accounts/` に置き、同じ Workspace を対象とする複数 Agent もファイルを共有しない。

## 取り込みと接続

ギャラリーと作成画面からファイルまたはフォルダを選び、内容を確認して作成する。ファイルの読み取り中は作成画面の切り替えを無効にする。ギャラリーと作成画面は、ソースの通知条件とスケジュールを表示言語で説明する。取り込みプレビューを閉じると直前の編集内容またはギャラリーに戻る。外部のソースとスケジュールは停止状態で作成する。未割り当ての MCP ソース定義は保持するが、DB 行を作らない。自動取り込みが必要な場合は、エージェント設定のイベントソースで登録済みの接続と条件を設定する。既存の接続割り当て、ソース条件、送信者許可リスト、イベントと履歴は維持する。置換済み・接続未割り当てのソース行は停止理由を表示し、再開できない。履歴の表示・条件の確認や編集・明示的な削除は引き続き利用できる。明示的にソースを削除すると Agent 内の定義からも外れ、書き出しでは復活しない。置換済みのソースは配布定義に含めない。

ソースの `connector` 参照は MCP ソースだけが持ち、MCP のコネクタを指す。カレンダー・会議ソースは MCP の接続変更・解除の影響を受けない。

想定コネクタはテンプレート詳細・作成画面・作成後の設定で、名前と必須／任意を示す黄色寄りのオレンジのバッジとして表示する。クリックすると用途と設定方法をポップオーバーで確認できる。作成画面・設定画面とも、バッジの下に接続割当のプルダウンを置かない。利用するコネクタの有効化と自動取り込みのイベントソースは、それぞれの設定で行う。

定義の識別・取得元、接続の割り当て、ソースの実体との対応は `agents.settingsJSON` に保存する。モデルと承認方式はこの Mac の設定を使い、定義に含めない。MCP の登録と、認証・実効権限の確認は別である。カレンダーと Web 検索は既存のアプリ設定を使う。

専用スキルはその Agent とワーカーだけに登録する。同名の account/package skill より専用スキルを優先するが、一般チャットのカタログを変更しない。専用スキルの起動時の手順と接続の役割は、既存の private prompt file を通して渡し、本文をプロセス引数に含めない。既存 Agent の SOUL、イベント、タイマー、履歴は維持する。旧 Account Analyst の専用スキルは初回の起動・書き出しで専用フォルダがない場合に補い、既存のコピーは上書きしない。

## 書き出しと検証

設定のエージェント名の右端にある書き出しアイコン（ホバーで「定義を書き出す」）は現在の SOUL・専用スキル・ソース条件・スケジュール・View をスナップショットし、確認した内容を保存する。対象は定義ファイルだけであり、`work/`、メモリー、認証情報、接続先の設定・ID、送信者の許可リスト、実行履歴は含めない。指示文・チャンネルやドメインの条件・素材に混入した機密情報は自動除去できないため、共有前に各ファイルを確認する。取り込んだ `views/` 配下のファイル一覧を保持し、登録外の補助ページ・素材も現在の内容で再書き出す。登録解除だけでは一覧から外れず、削除した補助ファイルは含めない。取り込み後に追加した未登録ファイルは探索しない。保存ダイアログで既存パッケージの置換を確定した場合は、パッケージの検証と新しいアーカイブの生成が完了してからアトミックに置き換える。

相対パスとトップレベルの保存先を制限し、リンク、隠しパス、`node_modules`、未宣言のスキル、未対応の schema version を拒否する。manifest は出力する整形済み JSON で256 KiBまでとし、入力ファイル自体にも同じ上限を適用する。ファイルは最大256件、1件4 MiB（スキルの補助ファイルは1 MiB）、合計16 MiB。フォルダの深さは16階層までとする。SOUL と Markdown は UTF-8。tar.gz の読み取りは24 MiBまで、ディレクトリとメタデータを含む entry は最大1,024件。共通の tar/gzip ストリームで内容をメモリーに読み取り、tar ヘッダーと gzip の CRC・終端を確認する。POSIX ustar・PAX と GNU の長いパスを扱う。ヘッダー・パディングを含む展開量は20 MiBまでとする。ファイル単位と合計の上限は展開後にも適用する。定義の256 KiBはファイル合計とは別枠とする。リンク、パスの重複、不正な相対パスを拒否し、検証前にディスクへ展開しない。取り込み時にコード、依存のインストール、View のコマンドを実行しない。新規ホームの準備後に DB へ公開し、失敗時は今回作成したホームだけを清掃する。既存ホームは採用・上書きしない。

View の登録は起動許可ではなく、アプリ型 View は既存の起動ごとの確認を維持する。エージェントの停止・スケジュールやソースの無効化・削除、View の登録解除は既存の設定画面から行う。Agent を削除しても分析ファイルは既存の保持規約に従う。

## Electrobun 版（Dahlia Bots）

Electrobun 版は Agent を Bot と呼び、取り込み・書き出し・ホームの定義ファイル名を `bot.json` に揃える。書き出しは Dahlia の schema 2 を使う。既存の `agent.json` は読み込まず、自動移行もしない。Swift 版は `agent.json` だけを受け付ける。

旧ホームの `agent.json` にだけ登録したビューは、一覧にも書き出しにも含まれない。引き継ぐ場合はアプリを終了してホームをバックアップし、`bot.json` がまだなければ同じホーム内で `agent.json` を `bot.json` にコピーする。すでに `bot.json` がある場合は上書きせず、必要なビューだけを再登録する。

ローカルの `.tar.gz` と Orca の共有 URL は同じ構成を読み込む。`dev.orca.bot-sharing/bot.json` に定義、ルートに `SOUL.md` と `skills/<名前>/` を置く。配布用の `dev.orca.bot-sharing/manifest.json` は省略できる。ルートの `bot.json` でも schema 1 なら Orca Bots の定義として読む。両方の定義を含む場合は拒否する。schema 2 に変換してから上記と同じ検証を行い、新しい schema は拒否する。

| Orca Bots | Dahlia |
| --- | --- |
| `name`・`purpose` | `identity.name`・`identity.summary.en` |
| `avatar.mascot`・`avatar.color` | 同じマスコット ID と `#rrggbb` の色だけ `identity.avatar`・`identity.color` |
| `skills`・`skills/<名前>/` | `skills` と専用スキル |
| `connectors` | MCP 接続の候補。取り込み元があれば同種の接続を割り当てられる |
| `eventSuggestions` の `gmail.new_email` | 自分宛てのメールを読む取り込み元 |
| `slack.mentioned` / `slack.message` | メンションと DM を読む取り込み元。`message` では参加チャンネルも対象 |
| `schedules` | 毎日・平日・曜日指定の固定時刻は cron または RRULE、15分以上の相対間隔は時刻指定のない RRULE のみ対応。予定名は1行80文字、指示は500文字まで（UTF-16単位）。毎時0分などの cron は相対間隔に変換しない |

対応するイベントごとに、イベント名・種別、任意の `textContains`、元の `prompt` を取り込み指示に変換する。本文の条件はモデルへの指示として渡す。確認画面に指示と間隔を表示する。取り込み元は接続とモデルの割り当て後も停止状態で、共有を許可すると30分ごとに新しいセッションで確認する。選んだ項目をイベント受信箱に記録する。外部への返信は実行しない。ローカルの会話 ID・配信設定・モデル選択・共有許可は書き出さない。

`tools`（MCP）、上記以外のイベント、`memory`、`avatar.png`、`outfit`、未知のフィールド、未宣言のファイル、変換できない予定、タイムゾーン、チャット以外の送信先は追加しない。確認画面の「追加しない内容」に種類ごとに表示する。予定はこの Mac の時刻で実行する。`setupNote` は信頼しない文字列として「提供元のメモ」に表示する。接続・ツール・権限は自動で追加しない。定義だけの JSON は空の `SOUL.md` で作成する。

URL は HTTPS だけを受け付け、リダイレクトは5回まで、各回 HTTPS とする。`https://share.orca.dev/bots/share/<ID>` は公開 API `https://share.onorca.dev/v1/bot-shares/<ID>` で現在の版を確認し、`download-grants` が発行した `https://storage.googleapis.com` の URL から取得する。大きさと SHA-256 が版の情報と一致しない場合は拒否する。その他の URL は `.tar.gz` または JSON として24 MiBまで読む。取得後はファイルと同じ確認・トークン・作成の流れを使う。
