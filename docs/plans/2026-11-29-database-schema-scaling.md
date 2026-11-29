# データベーススキーマ：データ増加への備え

対象: macOS アプリの SQLite（GRDB）スキーマと、チャット履歴を読むクエリ。Server の Postgres、Desktop v2、全文検索（FTS）の構成は対象外。
状態: 実装・自動検証済み（2026-11-29）。現在の契約は[自己学習](../spec/desktop/pi-self-learning.md#ふり返りの実行)に反映した。`./scripts/run-dev.sh` のアプリでの確認と、実際のモデルエラーでの確認が残る。

## 調査で分かったこと

2026-11-29 に、本番 DB（v66、読み取り専用で件数とサイズだけ）、開発用 DB（v69）、合成 DB の 3 つで確かめた。

### 現在の規模（本番）

- 191MB、86 テーブル、159 インデックス。7 か月で Meeting 465 件。
- `transcript_segments` 10.4 万行（1 Meeting 平均 223、最大 1,777）、`recording_audio_segments` 2.4 万行。
- チャットは 12 日分で 22 スレッド、779 item、29 run。最大のスレッドでも 107 item。
- このペースなら 10 年で文字起こし約 180 万行、録音セグメント約 40 万行。

今の規模で遅いクエリは 1 つもない。以下はすべて、データが増えたときの備えである。

### 見つかった問題

1. **統計情報がない。** `ANALYZE` も `PRAGMA optimize` もコードになく、本番・開発用とも `sqlite_stat1` がない。プランナーは行数を知らずにインデックスを選んでいる。
2. **他のインデックスと先頭列が重複するインデックスが 8 本ある**（本番・開発用で同じ結果）。書き込みのたびに余分な B-tree を更新している。上の 2 つは録音中に書き込みが続く表。

   | 表 | 不要なインデックス | 代わりに効くもの |
   | --- | --- | --- |
   | `transcript_segments` | `transcript_segments_on_meetingId`（2.6MB） | `(meetingId, startedAt, id)`、`(meetingId, createdAt)` |
   | `recording_audio_segments` | `recording_audio_segments_on_source_index` | 同じ列の UNIQUE 制約 |
   | `recording_audio_files` | `recording_audio_files_on_recordingSessionId` | UNIQUE `(recordingSessionId, source)` |
   | `recording_sessions` | `recording_sessions_on_meetingId` | `(meetingId, startedAt)` |
   | `meetings` | `meetings_on_projectId`、`meetings_on_workspace_id_createdAt` | それぞれに列を足したインデックス |
   | `instructions` | `instructions_on_workspace_id_name` | 同じ列の UNIQUE 制約 |
   | `sync_relation_history` | `sync_relation_identity` | 主キーの先頭 2 列 |

   `transcript_segments_on_meetingId_createdAt` は `TranscriptRecord` の `MAX(createdAt)` が使うので残す。
3. **インデックスのない外部キーが 19 個ある**（v69）。親の行を削除すると子の表を全件走査する。今は子がどれも 0〜68 行。使うほど増えるのは `agent_event_inbox(taskID / sourceID / agentID)`、`agent_reviews(threadID)`、`documents(workspace_id, meetingId)`、`chat_thread_launches(threadID)`。残りは同期系の表（`sync_*`、`workspace_import_destinations` など）で、現在は空。
4. **チャット履歴を全部読むクエリが 4 つある。** 1 スレッド 30 万 item（430MB）の合成 DB で測った。画面の履歴表示、追記、スレッド一覧、MCP の読み出しは同じ DB で 10ms 未満だった。

   | 処理 | 場所 | 合成 DB での時間 | 原因 |
   | --- | --- | --- | --- |
   | 学習レビューのスナップショット | `PiChatService+Learning.swift` `enqueueReview` | 0.31 秒、430MB を読む | スレッドの全 item を切り詰めずに保存し、プロンプトに入れる |
   | Optimizer の `recentRequests` | `PiChatService+Optimizer.swift` | 0.33 秒 | 最新 1,200 件のために全スレッドの全 item を解析して並べ替える |
   | 起動時の復旧 | `ChatThreadStore.recoverInterruptedThreads` | 75〜100ms（run 1 件ごと） | `WHERE runID=?` だけで絞り、`chat_items` を全表走査する |
   | fresh session の境界 | `freshSessionSequence`、`hasAssistantReply` | 0.26 秒 | マーカーのないスレッドでは全 item を走査する |

   本番では fresh session のマーカーを持つスレッドがまだ 1 つもないので、4 つめは現在すべてのスレッドで全件走査になっている（今は 1ms 未満）。

## 進め方

v1.9.0 は v66 まで出荷済み。出荷済みの表は新しい migration（v70）で変える。v67〜v69 で作った表は、その migration の定義を直接直す。

### 段階 1：監査テスト

migration 済みのインメモリ DB（`migratedInMemoryDatabase`）に対して、次の 2 つを検査するテストを足す。今のスキーマでは失敗し、その一覧が段階 2 の作業になる。

- すべての外部キーの子の列が、部分インデックスでないインデックスか主キーの先頭にある。
- 同じ表に、列の並びが他のインデックスの先頭と一致するインデックスがない（UNIQUE と部分インデックスは除く）。

### 段階 2：インデックスの整理

- v70 で重複 8 本を削除する。
- 外部キー用のインデックスを足す。例外の一覧を持たずに済むよう、19 個すべてに足す。v68 で作った `agent_event_inbox`、`agent_user_inbox`、`chat_thread_launches` は v68 の定義に足し、残りは v70 に入れる。

### 段階 3：統計情報

DB を開いて migration が済んだ後に、メインスレッド外で `PRAGMA analysis_limit=400; PRAGMA optimize=0x10002` を 1 回実行する。録音の開始を待たせない。アプリの終了時の実行は、DB を閉じる処理がアプリにないため入れなかった。起動のたびに実行されるので足りる。

### 段階 4：チャット履歴のクエリ

1. 復旧のクエリに `threadID = ?` を足す（`chat_items_run` に乗る。1 行）。
2. v70 で部分インデックス `chat_items(threadID, seq) WHERE json_extract(data, '$.freshSession') = 1` を足す。
3. `recentRequests` は、読む item の数に上限を付ける。スレッドの数を絞るだけでは、長い 1 スレッドの全 item を解析して並べ替える処理が残る（合成 DB で 615ms）。
   - 対象のスレッドを更新の新しい順に 50 件選ぶ（`chat_threads_listing`、除外条件は今と同じ）。
   - v70 で、対象のメッセージだけを含む部分インデックス `chat_items_requests` を足す：`chat_items(threadID, seq, createdAt, id) WHERE json_extract(data, '$.type') = 'message' AND json_extract(data, '$.role') IN ('user', 'assistant')`。条件は今の `recentRequests` と同じ。既存の `chat_items_messages` は `thread_notification` も含むので使わない。通知が続くスレッドでは、通知を読み飛ばす分だけ読み取り量が増え続けるためである（通知 3 万件の合成データで 18 万命令）。
   - スレッドごとに、最新のメッセージの ID・日時・seq だけを 1,200 件まで読む。`WHERE threadID = ? AND type = 'message' AND role IN ('user', 'assistant') ORDER BY seq DESC LIMIT 1200` で、`chat_items_requests` を末尾から読む。
   - キーを `createdAt`、`seq` の新しい順に並べ、全体の先頭 1,200 件を選んでから、その ID に対応する本文と由来を同じ読み取りトランザクション内で取得する。取得後は選んだ順に戻して、今と同じ組み立てに渡す。本文を読むのは全体で最大 1,200 件で、返すのは最新 300 件の依頼。
   - 候補のキーは最大 50 × 1,200 行、本文は全体で最大 1,200 行で、スレッドの長さにも、通知やツールの item の数にも依存しない。今との違いは、51 番目以降に古いスレッドを見ないことだけである（最新 1,200 件のメッセージが 50 を超えるスレッドにまたがるときだけ結果が変わる）。
4. 学習レビューは、全会話ではなく「前回のレビュー以降」の会話を、文字数の上限までスナップショットに入れる（2026-11-29 にユーザーが決めた）。レビューが見る範囲が変わるので、[自己学習の仕様](../spec/desktop/pi-self-learning.md)と同梱スキル `dahlia-guide` の該当箇所も直す。

   位置と範囲：

   - メモリーとスキルは別々の間隔でレビューするので、位置も種類ごとに持つ。v70 で `chat_threads` に `memoryReviewedSeq` と `skillReviewedSeq` を足す。既定値は -1 で、既存のスレッドも最初から読む（本番の最大のスレッドは 107 item）。既存の回数カウンター `memoryTurns`、`skillIterations` と対になる。
   - スナップショットは種類ごとに作る。その種類の位置より後の item を `seq` の古い順に読み、文字数の上限に達したところで止める。1 件で上限を超える item は切り詰めて入れる。
   - v70 で `agent_reviews` に `throughSeq`（スナップショットに入れた最後の `seq`、NULL 可）を足す。予約では位置を進めない。v70 より前に予約されたレビューは `throughSeq` が NULL で、終わっても位置を進めない。

   予約：

   - 同じスレッド・同じ種類のレビューが予約中（`pending`）または実行中（`running`）なら、新しく予約しない。今は予約中だけを見ている。位置が進む前に同じ範囲をもう一度渡すことがなくなる。
   - 回数カウンターは今と同じく、予約できたときに戻す。予約を見送ったときは戻さないので、次のユーザーの run の終了時にもう一度予約を試みる。
   - 上限で途中までしか入らなかったときも、回数カウンターを戻さない。続きは次のユーザーの run の終了時に予約する。完了時に続きを自動で予約することはしない（ユーザーが何もしていないのに、モデルの費用がまとまって発生するため）。

   終わり方：

   今のレビューのループは `message_end` の `stopReason` を見ておらず、モデルの呼び出しがエラーで終わっても `completed` になる（通常のチャットは `PiChatService` で見ている）。このままでは、エラーになった範囲を位置が飛ばしてしまう。終わり方を 3 つに分ける。

   | 終わり方 | 条件 | `status` | 位置 | 失敗の回数 |
   | --- | --- | --- | --- | --- |
   | 完了 | 最後の応答の `stopReason` が `error` でない | `completed` | `MAX(今の位置, throughSeq)` に進める | — |
   | 中断 | 録音の開始、再起動、設定での無効化、モデルが使えない、そのほかの例外 | `interrupted` / `cancelled` | 進めない | 数えない |
   | 失敗 | 最後の応答の `stopReason` が `error` | `failed`（新しい値） | 進めない | 数える |

   - 位置を進めるのは `finishReview` の同じトランザクションで行う。中断と失敗では、次のレビューが同じ位置から読み直す。
   - 失敗したレビューに 3 回以上含まれた Item だけを飛ばす。予約の前に、その種類の `status = 'failed'` で `throughSeq` が今の位置より後の行を、大きい順に 3 件まで読む。3 件あれば、位置を 3 番目の `throughSeq` まで進めてからスナップショットを作り、`ErrorReportingService` に記録する。過去の開始位置は今の位置以下なので、その終端までの各 Item が 3 回の失敗に含まれたと分かる。途中で追加された新しい Item は、各 Item が 3 回の失敗に含まれるまで飛ばさない。回数のための列は足さない。
   - 飛ばしたときに失うのは、最大で上限 1 回分の会話からの学習である。会話は残る。飛ばさなければ、そのスレッドの学習が以後すべて止まる。
   - `failed` を足すので、`agent_reviews.status` を読む画面と `agent_system_runs` への記録が新しい値を扱えることを確かめる。

### 段階 5：計測の再実行

合成 DB（1 スレッド 30 万 item、3 万 run、他 200 スレッド）を作り直し、上の表の 4 つがすべて 10ms 未満になることを確かめる。

実行計画に `SCAN chat_items` が出ないことの検査では足りない。`SEARCH … (threadID=?)` と表示されても、スレッドの全 item を読むクエリがあるためである。テストでは処理量を直接比べる。段階 4 の 4 つのクエリを、item 数が 10 倍違う 2 つのスレッドに対して実行し（`recentRequests` は、通知とツールの item だけが 10 倍違うスレッドでも実行する）、SQLite の VM 命令数（`sqlite3_progress_handler` で数える）が 2 倍未満に収まることを検査する。

2026-11-29 に、段階 4 の 2〜4 の案を 3 万 item と 30 万 item のスレッドで試した。命令数はどちらも同じだった。

| クエリ | 3 万 item | 30 万 item |
| --- | --- | --- |
| `recentRequests` のスレッドごとの読み出し（1,200 行、`chat_items_requests`） | 22,800 命令 | 22,800 命令 |
| 同上、メッセージの後に通知とツールの item が 3,000 件 / 30 万件続くスレッド | 22,800 命令 | 22,800 命令 |
| fresh session の境界（マーカーなし、部分インデックスあり） | 100 命令未満 | 100 命令未満 |
| レビューの範囲読み出し（位置以降の 2,000 行） | 26,000 命令、1.4ms | 26,000 命令、1.2ms |

## 実装で決めたこと

- v68 で作った表（`agent_event_inbox`、`agent_user_inbox`、`chat_thread_launches`）の外部キーのインデックスは v68 の定義に入れ、残りは v70（`v70_schemaScaling`）に入れた。v67〜v69 は未リリースで、その版のバックアップの復元は考えなくてよい（2026-11-29 にユーザーが確認）。すでに v68 を適用した開発用 DB には、この 5 本は作られない。
- 古い版から移行した DB には、同期とアーカイブの一部の表がないことがある。v70 は表があるときだけインデックスを作る。
- スナップショットの文字数の上限は 10 万字にした（`PiChatService.reviewSnapshotCharacterLimit`）。ふり返りの入力の上限（既定 12 万トークン）に収まる大きさとして選んだ。
- 読む Item がないスレッドでは、ふり返りを予約しない。
- 終わり方の分類：最後の応答の `stopReason` が `error`、または応答がないまま終わったら `failed`。`aborted`、`agent_settled` の `aborted`、settle する前のプロセスの終了は `interrupted`。
- `recentRequests` が対象にするスレッドの数は 50（`PiChatService.optimizerThreadLimit`）。

## 完了条件

- [x] 監査テストが通る（集計行で実行を確認）。
- [x] v66 の DB から v70 への migration のテストが通り、行数が変わらない。本番 DB のコピー（v66）でも 0.29 秒で移行し、行数と `foreign_key_check` を確かめた。`PRAGMA optimize` は 16ms で統計を 126 行作った。
- [ ] 合成 DB で、段階 4 の 4 つのクエリが 10ms 未満。時間は Swift では測っていない（命令数は次の項目で検査）。
- [x] 段階 4 の 4 つのクエリの VM 命令数が、スレッドの item 数を 10 倍にしても 2 倍未満（テストで検査）。
- [x] `recentRequests` が、長い 1 スレッドを含むデータで最新 300 件の依頼を返す（テストで検査）。
- [x] メモリーとスキルの間隔が違う設定で、どちらのレビューも位置以降の会話を漏れなく受け取る（テストで検査）。
- [x] レビューが `interrupted` または `cancelled` で終わった後、次のレビューが同じ範囲をもう一度受け取る（テストで検査）。
- [x] 同じ種類のレビューが実行中の間は予約されず、回数カウンターが戻らない（テストで検査）。
- [x] 最後の応答の `stopReason` が `error` のレビューが `failed` になり、位置が進まない（分類と位置をそれぞれテストで検査。Pi を通した一続きのテストはない）。
- [x] 同じ位置で 3 回失敗した後、次のレビューがその範囲より後から始まる（テストで検査）。
- [x] `swift test --experimental-maximum-parallelization-width 4`（3090 tests）と `CI=true ./scripts/lint.sh` が通る。
- [ ] 本番 DB のコピーで v70 を適用し、録音・検索・チャットが動くことを `./scripts/run-dev.sh` のアプリで確かめる。

## 未解決事項

1. スナップショットの文字数の上限（10 万字）が実際のふり返りで足りるか。
2. Workspace や Meeting を削除したときのカスケード削除の時間は測っていない。段階 2 の後に、本番 DB のコピーで測る。
3. Pi がモデルのエラーを `stopReason: "error"` で知らせることは、Curator の既存の扱いと偽の Pi で確かめただけである。実際のモデルエラーでは確かめていない。
4. 全文検索（FTS）の規模特性と、SwiftUI 側の描画負荷は調べていない。
5. 本番 DB に `jobs_background` の未処理（`fts`、131 件）が残っていた。スキーマの問題かは未確認。

## やらないこと

- チャット系の表の `threadID` を TEXT（36 バイト）から BLOB に変える。出荷済みで、得が小さい。
- 廃止済みのベクトル検索の表 `search_documents_vec`（352 行）の削除。
- `recording_sessions.processingJSON`（1 行平均 13KB）の分割。読み書きの頻度が低い。
