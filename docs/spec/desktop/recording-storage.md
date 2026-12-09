# 録音ストレージと保存期間

対象: Desktop。採択: 2026-07-15。保存期間の規則: 2026-08-26 に採択。以下は設計上の保証で、全項目の実装・検証完了を意味しない。現在の適合状況は [Architecture](../../../ARCHITECTURE.md#conformance-status) を参照する。

## 決定と理由

録音の保全は、単一の長時間 CAF、所有権の不明な復旧、DB とファイルの非原子的な更新を避けて行う。短い CAF segment、不変な完成ファイル、process lock / session lease、永続状態機械を `RecordingAudioStore` の mutation 境界へ集約する。capture runtime は `RecordingSessionController` が所有し、callback に sync、hash、DB write を持ち込まない。

## 所有境界

- interactive instance は1つ。Launch Services の二重起動禁止に加え、DB の read-write open / recovery / recording より前に process-wide non-blocking `flock` を取得する。競合側は無変更で終了する。
- session の `.lease` も排他的に保持し、取得できない session は復旧・削除しない。PID、時刻、`endedAt` を liveness の根拠にせず、期限による lock 奪取もしない。
- 新規録音だけを segment 方式で扱う。既存 Meeting、session、transcript と旧録音 metadata を保持し、旧 managed single-CAF / Vault CAF は新しい復旧・再文字起こし・retention の対象へ backfill しない。親を明示削除する既存 cleanup は維持する。
- Data Protection、FileVault UI、backup exclusion、App Sandbox、app-level encryption は別判断とする。

## Segment と保全済み範囲

音源ごとに60秒を rotation 目標とし、frame 境界で次 writer を準備してから旧 writer を callback 外で確定する。finalizer は音源内で直列化する。60秒は RPO や hard deadline ではない。

1. 通常は active 1本 + finalizing 1本。遅延時は finalizing backlog を最大2本まで許容する。
2. backlog 上限では rotation を延期して active を伸長し、解消後に再開する。
3. append failure、disk 安全下限、測定で定めた有限の時間 / byte budget 到達時だけ error stop する。無制限のまま rollout しない。

未確定範囲は通常最大2本、縮退時最大3本。件数、pending bytes、最古の確定開始時刻を観測し、縮退と保全済み区間を UI で区別する。

開始 transaction で参加済み `requiredSources` と各 source の progress を登録し、session 中に暗黙除外しない。`durableThroughOffsetSeconds` は先頭から連続した ready segment の終端だけを示す。全 source の最小値を `fullyDurableThroughOffsetSeconds` として導出し、重複保存しない。sample rate の異なる音源を共通 frame count で比較しない。開始できなかった音源は別途 capture failure として表示する。

segment index と一意な generation / path を先に登録し、排他的 create を使う。既存 partial を消さず、ready CAF は上書きしない。range は file-local frame と session offset を保持し、segment 境界で分割する。

## 確定手順

1. 旧 writer を seal し、`sealedFrameCount` を確定する。
2. DB で `recording → finalizing`、予定 path と開始時刻を commit する。失敗時は publish しない。
3. writer queue を drain して CAF を close し、`F_FULLFSYNC` する。
4. readable format、sample rate、channel count、sealed frames を検証し、byte count と SHA-256 を計算する。
5. 検証済み metadata と digest 一式を `finalizing` のまま DB へ commit する。この barrier 前に rename しない。
6. 同じ directory の一意な final path へ rename する。既存 final の事前削除・置換はしない。
7. DB で `ready` と final metadata を commit し、同じ transaction で連続 ready 範囲の source cursor を進める。

DB と file は同一 atomic commit にできないため、中間状態から roll forward する。publish 後の final 自身から期待 digest を後付けして自己認証しない。

## 復旧と削除

| State / observation | Action |
| --- | --- |
| recording + partial、lease 取得可能 | readable な最後の frame まで seal して finalizing へ進める |
| recording + final | 期待 integrity metadata がなければ保持して failed |
| finalizing + partial | 保存済み sealed frames と integrity metadata を確認し確定を再開 |
| finalizing + final | publish 前の format / frame / byte / digest 一式と一致する場合だけ ready |
| ready + 一致する final | 無変更 |
| ready + missing / mismatch | failed。自動再作成・上書き・削除しない |
| purgePending + expected file | root / generation / path を再検証して unlink、不在確認後に purged |
| purgePending + 不在 | purged |
| purgePending + 曖昧な path / file | 自動 unlink せず参照と file を保持して failed |

partial と final が両方あれば期待 metadata と一致する方だけを採用し、他方を同じ処理内で消さない。選べない場合は両方保持して failed。未知 generation / orphan を age だけで削除せず、permission / volume unavailable を missing や corruption と混同しない。再試行可能な unlink 失敗では参照と purgePending を保持する。

文字起こしは検証済み ready segment だけを使い、結果一式と `batchCompletedAt` の DB commit 前に元音声を消さない。保存期間による削除と session 単位の破棄は DB の purgePending → unlink → 不在確認 → purged の順。Meeting / Workspace / Project の明示削除は capture／reader lease を保持し、清掃計画を永続化 → 原本を元パスに残して親レコードの DB commit → 音声の清掃とする。DB 失敗時は計画だけを取り消し、音声の復元を必要としない。途中終了後は親レコードが残る計画をファイルに触れず取り消し、削除済みなら清掃を再試行する。清掃前に永続ボリューム UUID を確認し、各ファイルは記録した親パスの同一性をルート側から検証した後に inode・作成時刻を照合する。親パスが差し替えられていれば配下に触れず計画を保持する。計画を消す前にもボリュームの同一性と利用可能性を再確認する。不在・同一性不明・UUID 未提供のボリュームでは原本と計画を保持し、自動的な容量回収を保証しない。同じパスに置き換えられたファイルは削除しない。アーカイブも配下のファイルを個別に計画・照合し、シンボリックリンクをたどらない。ディレクトリは空の場合だけ非再帰的に削除し、計画後に追加された内容を保持する。DB commit 後の清掃失敗は削除の成功を変えず、記録を残して次回起動時に再試行する。清掃の失敗は他の Workspace へのアクセスやアプリ起動を妨げない。録音中、文字起こし中、finalizing／purgePending は親削除を拒否する。Workspace 登録解除では明示的に Workspace 内へ保存した旧音声を保持する。

現在の retention は次節の保存期間を適用する。非公開の grace copy は作らない。purged は live path の不在であり、backup / snapshot を含む secure erase を意味しない。

## 保存期間

バッチ録音は既定3日、無期限 / 1 / 3 / 7 / 14日から選ぶ。現在設定を endedAt と batchCompletedAt の遅い方から計算し、過去 session にも適用する。個別 TTL / 保持例外は保存しない。文字起こし成功済み・再処理中でない・failed segment のない session だけを既存 purge state machine で自動削除する。

既存の「保持」を選んでいた利用者は無期限、その他は3日として扱う。即時削除は提供しない。利用者が選ぶまで既定値を UserDefaults に書かない。期間短縮は期限超過した既存録音の即時削除を確認し、purge 開始後に設定を戻しても復元しない。リアルタイム文字起こしは音声を保存しないため対象外。

保存期間は現在の設定で判定し、session ごとの固定方針を持たない。旧 retention column は migration 履歴だけに残し、runtime は参照しない。immutable segment、失敗時の保持、purge intent、active / ambiguous な音声の削除拒否は保つ。

## 制約

管理 root は0700、CAF / lease / metadata は0600。破壊操作の直前に canonical root を検証し、絶対 path、`..`、symlink で root 外を操作しない。内容、full path、digest、音声由来 metadata を通常 log / Sentry に送らない。POSIX permission は同一ユーザーの malware や root への防御ではない。SSD / volume 故障、紛失、未確定 segment の無損失、全物理コピーの消去は保証しない。

ファイル数、DB 行、I/O と reconciliation が増える代わりに損失範囲を限定する。

## 新規バッチ録音と互換 M4A

Desktop の新規バッチ録音は M4A へ結合せず、検証済み CAF を保持期間の正本とする。既存のローカル M4A は互換入力として読み取り、期限前に削除・再変換しない。準備途中の旧ローカル archive は再開せず保持し、期限到達時は CAF と同じ purge 処理で削除する。

Desktop は Server Workspace、Server への音声アップロード、Server の保持期間判定を実行しない。出荷済み DB の旧カラムと行は維持する。Server 側の保管契約は [録音音声の結合保存と Server 保管](../shared/recording-audio-archive.md) に従う。

## 制約と検証

実 process / file system での lock 競合、各 commit / sync / rename の前後での crash、DB × partial/final の状態 matrix、同長 digest mismatch、frame 連続性、backlog 縮退、複数音源 cursor、unlink 再試行、root guard、既存データ保持は、本文の規則を満たすことを検証する対象である。本文は rollout 完了を示さない。実装の適合状況は Architecture とテストで確認する。

## 却下した案

- 単一 CAF の rename 強化: 所有権・障害範囲・耐久性の問題を解決しないため。
- 同一 volume への二重書き込み: 所有権・障害範囲・耐久性の問題を解決しないため。
- SQLite BLOB への録音: 所有権・障害範囲・耐久性の問題を解決しないため。
- user folder への直接録音: 所有権・障害範囲・耐久性の問題を解決しないため。
- Launch Services / NSFileCoordinator だけによる排他: 所有権・障害範囲・耐久性の問題を解決しないため。
- `.completeUnlessOpen` の既定採用: 画面ロック中の transcription と削除を止める可能性があるため。

## 未適合・未検証

- 未検証: 上記「制約と検証」の項目の完了は本文から確認できない。
