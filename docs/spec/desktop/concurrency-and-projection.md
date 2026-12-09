# 実行コンテキストと UI projection

対象: Desktop。採択: 2026-07-14〜07-24。現在の規範・適合状況は [Architecture](../../../ARCHITECTURE.md)、runtime flow は [音声・文字起こし](../../architecture/audio-transcription-data-flow.md) を正本とする。

## 録音と保存の分離

MainActor の store を debounce 保存すると、描画停止が確定文字起こしの保存まで止まる。そのため recognition → pipeline → persistence writer と UI projection を分離する。通常の逐次保存は一本化し、遅い UI snapshot が新しい翻訳を巻き戻さない。

音声、確定文字起こし、確定翻訳、録音 range は UI の都合で捨てない。preview / preview translation は durable lane に入れず、nil の確定翻訳で保存済み値を消さない。正常停止は capture / recognition / pipeline / writer を順に drain し、pending flush 成功後だけ session / meeting を完了する。reset も flush 後。追記取消しは当該 session だけに限定する。

## 実行コンテキスト

機能ではなく処理段階を recording-critical、durable、interactive UI、rebuildable UI に分類する。小さく有界で I/O・外部 callback・長い lock 待機のない処理は同期のまま保ち、capture ごとの Task / actor hop を増やさない。

DB、disk、network、同期 OS query、入力依存の decode / parse は lifecycle を持つ MainActor 外の owner へ置く。ソース内の `Task.detached` は lint で拒否する。MainActor 外の disk・同期 OS query・解析は、処理内容が明確な `@concurrent` メソッドへ置く。DB の読み取りは GRDB の非同期読み取りを使う。Task で包んだだけで isolation が変わると考えず、actor を専用 thread / priority queue とも扱わない。mutable runtime は actor 等が所有し、ViewModel は要求と UI 状態を扱う。

操作受付と shell / progress は処理完了前に示す。user-initiated work を prefetch より優先し、不要処理を cancel、identity / generation で stale result を破棄する。queue ごとに容量、overflow の意味、cancel / finish owner、drain 範囲、最初の失敗の返却先を定める。

負荷時は不要な speculative work、再生成可能な表示の頻度・範囲・品質の順に下げる。interactive UI は進行を伝え、durable は順序を守って待つか明示失敗、recording-critical は UI を待たず容量超過を録音 error にする。

## 確定イベントの backlog

pipeline ingress と SQLite writer retry は、それぞれ最大 4,096 event / UTF-8 text 8 MiB とする。
書き込み中の batch も使用量へ含める。単独で 8 MiB を超える event は、他の pending event がないときだけ
1 件を受け付け、本文を切り詰めない。これは全 transcript の保持上限ではなく、未 commit の backlog の予算である。

容量不足時は認識結果・確定翻訳の送り手を suspension で待たせる。per-event Task や第二の retry queue を作らず、
audio router / segmented audio writer はこの待機を通らない。producer は enqueue を await し、未完了の enqueue を
所有したまま recognition を drain する。pipeline は worker へ flush を要求し、容量が空いてから durable ingress を確定する。
UI と observer を待つ前に ingress を確定する順序は維持する。

writer は retry backlog に空きができるまで既存 batch を single-flight で flush し、失敗時は既存の指数 backoff で待つ。
待機中の新規 batch は呼び出し元が所有し、同じ event を二重登録しない。正常停止は認識・翻訳と受付待機を drain してから
pipeline を閉じ、最後に writer を flush する。保存不能時に成功を返したり、未 commit の本文を破棄したりしない。
ストレージの長時間停止では確定処理・停止完了が待機する。MainActor 停止とストレージ停止の保証範囲は分ける。

## Transcript projection

確定 transcript は SQLite が正本。初期末尾200件、前後100件、保持最大300件の keyset pagination を採用し、cursor は startTime + ID。同時 page request は1件、反対端を削って semantic scroll anchor を維持する。追加読込失敗では既存表示を残す。summary / export は表示 window ではなく MainActor 外で DB 全文を読む。

UI backlog は reload required へ集約できるが、DB flush barrier 成功後だけ再読込する。失敗時は intent を保持して backoff retry。DB で復元不能な control state は対象別 latest-wins、最大50件として意味を保持する。履歴閲覧中の新規 event は viewport に挿入せず末尾への案内を出す。

停止時の UI worker 待ちは最大2秒、以後は再生成可能な projection の drain を打ち切れる。durable flush は打ち切らず、bounded store snapshot を保存 fallback に使わない。

文字起こしタブの行は `TranscriptWebSurface` が WebContent プロセスで描画し、その layout は MainActor を止めない。Swift は `TranscriptStore` の表示範囲と前回送った内容の差分（並び順と、新しい行・変わった行）だけを送る。送信は表示面ごとに1件で、Web がその更新を描いたフレームで返す `presented` を受けるまで次を送らない。待つ間の変更は次の差分にまとまるので、未送信の量は表示範囲を超えない。隠れたページはフレームを描かないため、DOM へ反映した時点で返す。表示中に2秒返らないか WebContent が終了した場合は読み込み直して全行を送り直し、`hangProcess=web` として報告する。表示範囲の持ち主（Meeting）が変わったら全行を送り直す。

## チャットの会話

AI チャットの会話（本文・推論・ツール記録・添付画像・区切り・作業ログ・関連スレッドとその承認）は `ChatWebSurface` が WebContent プロセスで描画し、その解析と layout は MainActor を止めない。入力欄、入力欄の上の承認と質問、履歴一覧、空の状態はネイティブのまま残す。会話は最大40メッセージを表示する。セッションが表示状態を所有し、最新表示では末尾40件を追従して、40件をまたぐ送信でも直前のプロンプトと返信を同時に残す。履歴閲覧ではメッセージ ID で範囲と隣接ページを固定し、ネイティブの「前のメッセージ」「次のメッセージ」で移動する。端数を含めて隣接し、前後へ戻っても同じ範囲を表示する。「次のメッセージ」で末尾に達しても範囲を固定し、「最新のメッセージ」で末尾の追従に戻る。過去分の取得中や取得できない間は取得ボタンを無効にし、取得可能になれば再び操作できる。取得とエラーからの再試行は同じセッション更新を通す。取得中に別のページへ移動した場合は、取得完了後も選んだメッセージを維持する。ツール結果が取得済みの呼び出し行へ統合された場合も、残るメッセージを基準に閲覧範囲を維持し、取得を待っていたページでは取得範囲の直近最大40件を表示し、次のページには残る既存の履歴を保持する。追加の履歴がなければページとスクロール位置を変えない。ページの先頭では直前のユーザーのコンテキストを引き継ぎ、会議から一般チャットへの切り替えも表示する。セッションは取得済みの全履歴を保持するが、Swift の行・画像の組み立てとページの DOM は表示中の範囲だけを対象にする。Swift は会話の行を組み立て（表示する文字列は Swift で地域化し、会議トークンは名前に置き換える）、前回送った内容との差分（並び順と、新しい行・変わった行）だけを送る。送信・`presented`・表示中2秒の回復・全行の再送は文字起こしの表示面と同じで、`hangProcess=web` として報告する。会話（セッション）が変わったら全行を送り直す。開閉操作ではボタンのキーボードフォーカスを維持し、ページの言語はアプリの表示言語に合わせる。開閉の状態はページの状態で、読み込み直すと閉じた状態に戻る。

Markdown は markdown-it で解析する。生の HTML は文字として表示し、`javascript:` などのリンクは作らない。ページの CSP は同梱スクリプトと `dahlia-chat:` の画像（添付画像とエージェントのアバター）だけを許可し、外部の画像やスクリプトを読み込まない。リンクはページ内で開かず、Web とメールのリンクは既定のアプリで、キャンバスのリンクは Dahlia で開く。stream 中の返信は最上位ブロックごとの HTML に分け、変わったブロックだけを差し替えるので、変わらないブロックの layout と選択範囲は残る。受信済みの本文はセッションが完全に保持し、表示面はその projection である。本文・projection を診断へ送らない。

## 保証の範囲

保証対象は MainActor / UI の一時停止に対する進行。process-wide deadlock / crash / OOM / OS 停止まで actor 分離で防ぐとは扱わない。個別の画像サイズ・cache 実装は横断規範にしない。

## 未適合・未検証

- 検証対象: SQLite stall 中の ingress / retry 上限、backpressure 解除後の全件保存、独立した音声受付と正常停止の drain。
- 未確定: 録音 helper process の要否。再現・損失・復旧要件を計測してから別判断にする。
- 未検証: UI sink 停止中の保存進行、同時刻 pagination、世代変更、flush failure、停止順序。
- 未検証: ライブ字幕とライブ文字起こしの応答性は、録音を伴うため実機で計測していない。
- 未検証: 極端に長い応答が並ぶ会話を開いた直後の WebContent での初回 layout 時間は計測していない。
- 未検証: 合成 DB（1 スレッド 30 万 Item・3 万 run、ほか 200 スレッド）で、復旧・fresh session 境界・`recentRequests`・学習 snapshot の 4 クエリを Swift から実行したとき、それぞれ 10 ms 未満になるか。SQLite の VM 命令数の検査は、Swift 経由の実時間の計測とは分ける。
- 未検証: リリース済み DB の使い捨てコピーを現行 schema へ更新した後の、`./scripts/run-dev.sh` のアプリでの録音・検索・チャットの一続きの動作と、Workspace / Meeting のカスケード削除時間。ユーザーが利用中の DB は検証に使わない。
- 未検証: 大規模 DB での全文検索（FTS）の規模特性と SwiftUI の描画負荷、背景の FTS ジョブの滞留がスキーマに起因するか。

## 却下した案

- 全同期 API の actor 化: 不要な lifecycle と priority inversion を増やすため。
- 単一 global worker: 不要な lifecycle と priority inversion を増やすため。
- サイドバーの `NSTableView` 化: 行のフレーム追跡と行ごとの設定監視を外した `List` で、250 ms 以上の停止がなくなった。予定・Project の開閉・複数選択・名前変更の作り直しに見合わない（2026-11-20）。
