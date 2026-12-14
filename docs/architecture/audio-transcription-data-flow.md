# 音声・文字起こしデータフロー

この文書は、Dahlia が microphone／system audio を受け取ってから、録音音声または文字起こしを正本として
永続化するまでの現在のデータフローを示す。横断的な信頼性 contract は
[`ARCHITECTURE.md`](../../ARCHITECTURE.md)、テーマ別の契約は [Spec index](../spec/README.md) を参照する。

対象は capture、録音、逐次認識、ライブ字幕、MCP へのライブ文字起こし供給、リアルタイム／バッチ文字起こしの
SQLite 保存までとする。要約、書き出し、チャットでの利用方法、音声の保持期限と削除 protocol の詳細は扱わない。

最終確認日: 2026-10-02

## まず確認すること

新しい録音はすべて音声を保存し、停止後に最終文字起こしと要約を生成する。内部の `batch` 録音器・ジョブを再利用する。
旧 `realtime` セッションの読み取りは維持するが、新規録音の方式選択UIは置かない。

- 「ライブ文字起こしで初版を作成」は既定OFF。ONでは確定発話を初版として保存し、最終文字起こしの保存成功まで保持する。録音パネルの「キャンバスの更新」をONにして始めた録音も、この設定によらず初版を保存する。
- 「キャンバスの更新」は、保存済みの初版とスクリーンショットを約1秒おきに保存順で読み、会議のチャットへ送る。保存の経路には何も足さず、失敗しても録音に何も返さない。
- 停止時は永続化とスクリーンショットの保存が終わった後、最終文字起こしを始める前に、未配信の初版と画像 ID を固定する。チャットへの残りの配信はそのメモリ上の写しを使い、録音停止は画像の読み込みやモデルを待たない。
- ライブ字幕と初版保存は独立したconsumer。同じ音源の認識器を共有し、字幕だけをONにしても初版を保存しない。MCP の確定文配信は保存済みの文字起こしを読むので、録音中に届くのは初版が ON のときだけで、OFF でも録音後の最終文字起こしが保存された時点で届く。
- 「録音終了後に自動処理」は既定ON。OFFでは確認画面から同じ処理経路を開始する。
- 文字起こしの言語と自動検出の有無、ライブ字幕、自動スクリーンショット、会議終了での録音停止、要約の書き出し、会議リンクを開くアプリは、このMacのアプリ設定が所有する。設定の「ミーティング」>「録音と文字起こし」でデータ処理を、「ミーティング」>「会議リンク」でリンクを開くアプリを変更する。同じ画面に置くライブ初版と録音後の自動処理は、要約モデル・スタイルと同じ「Dahlia AI」の AI 設定に保存する。Workspaceで共有する生成設定は出力言語のみ。これらはアプリ側の設定であり、Serverへ同期しない。
- Desktopからの文字起こしはApple Speech、要約は内蔵 Pi で行う。モデルは ChatGPT／Claude のサブスクリプションと、プロバイダーアカウント（Databricks の接続、Dahlia account）の Gateway から選ぶ。Webから明示的に開始した処理はServerで行う ([仕様](../spec/shared/account-scoped-desktop-inference.md))。

設定の「録音と文字起こし」では、音声からライブ認識・最終文字起こしへの分岐、文字起こしから要約への経路、および映像からスクリーンショット取得を経て検索用画像認識へ進む経路を図で示す。要約は画像も直接参照するが、図では簡略化のためその線を省く。検索用の画像認識結果は要約の入力に使わない。「文字起こし」「ライブ字幕」「スクリーンショット取得」を選ぶと、それぞれの言語・自動処理・録音停止・字幕表示・翻訳・画像取得間隔・共有領域などの設定を図の下に表示する。ライブ字幕の設定では、初版作成を先頭の「文字起こしの初版」セクションに分け、字幕表示・言語・マイク入力・表示する発話数を後続の「ライブ字幕」セクションにまとめる。字幕がOFFでも、言語・マイク入力・表示する発話数を変更できる。タブは置かず、旧文字起こし・ライブ字幕・スクリーンショット設定へのリンクも対応する図の項目へ誘導する。会議リンクを開くアプリは、サイドバーの独立した「会議リンク」で設定する。要約生成と検索用画像認識は「ワークスペース設定」枠内のカードとして示し、矢印を各カードへつなぐ。枠を選ぶと共通の出力言語を表示し、変更ボタンからワークスペース設定へ移動する。

`RecordingProcessing` は録音開始時の方式、ライブ初版、自動処理、言語、モデル・詳細度とジョブIDを
`recording_sessions.processingJSON` に保存する。以後の設定変更で録音中の方針を変えない。
Server設定の読込や通信成功を録音開始条件にしない。このMacのアカウント別設定と共有出力言語を開始時に固定し、再試行でも同じ設定を使用する。
録音の保存完了後、既存のMac文字起こしcoordinatorと要約処理へ接続し、再起動時は保存済み段階から復旧する。
旧remote処理のJSONは読み取るが自動再開せず、Macで再実行できる失敗として表示する。
同じ会議の処理は既存キューで順番に実行し、永続化した別々のジョブは統合せず、それぞれの完了状態を保存する。
明示的な再文字起こしは初回処理設定と分離する。Desktopは保持中のCAFを優先し、手元の音声が削除済みならServerのM4Aを認可・checksum検証付きで一時取得する。
どちらも区間別の自動言語判定とApple Speechで全文を再生成する。成功時だけ文字起こしをatomicに置換し、既存要約を変更しない。

Desktopは最終文字起こしを保存してから要約する。Webの二段階方式も保存済み文字起こしを要約入力にし、音声からの直接生成も引き続き利用できる。
キャンセルと既存の競合検出は遅延した結果の上書きを防ぐ。
失敗時も録音と既存の結果を保持する。処理成功による録音の即時削除は行わず、アーカイブ・保存期間・明示的削除の既存方針に従う。

文字起こし言語は保存音声のrange metadataとApple Speechによる最終文字起こしに使う。
ライブ字幕言語は共有する逐次認識器（初版・字幕）に使い、「ミーティング」の処理フローで「ライブ字幕」を選ぶと表示する。この言語を変更してもCAF rangeは切り替えない。
要約の出力言語はこれらと別の設定である。

## モードとライブ機能の組み合わせ

`TranscriptionSessionPlan` が、ライブ初版とライブ機能から必要なruntimeを導出する。以下は旧セッションの互換経路も含む。新規batchセッションで `liveTranscriptDraftEnabled` がONなら、他のライブconsumerにかかわらず音源ごとに1個の認識器を使用し、確定イベントを初版へ保存する。

| 最終方式 | ライブ初版 | ライブ字幕 | 音源ごとの認識器 | 録音中の初版保存 |
| --- | --- | --- | --- | --- |
| realtime（互換） | 任意 | 任意 | 1 | あり |
| batch | on | 任意 | 1 | あり |
| batch | off | on | 1 | なし |
| batch | off | off | 0 | なし |

batch の最終結果は ready CAF から生成する。字幕だけを ON にしても初版保存は有効にせず、MCP へは未確定文を配信しない。AI Chat から認識器を有効にする経路はない。

## 用語と保存保証

| 用語 | この文書での意味 |
| --- | --- |
| accepted | owner が入力を処理対象として受理した状態。メモリ上の queue への受理だけでは、process 終了に耐える保存ではない |
| in-flight | callback、queue、worker、actor のいずれかで処理中の状態 |
| finalizing | audio segment を seal し、同期、検証、publish、DB 更新を進めている状態 |
| durable | Dahlia が正本として再読込できる永続化境界を完了した状態 |
| visible | UI projection に反映された状態。durable であることを意味しない |
| rebuildable | 別の durable source of truth から再生成でき、負荷時に集約または破棄できる状態 |

録音 callback から writer queue に入った音声と、`TranscriptionEventPipeline` の persistence lane に入った
確定イベントは、MainActor の停止から独立して処理を継続できる。ただし、これらはメモリ上の受理であり、
process crash に耐える durable commit ではない。

## 全体フロー

```mermaid
flowchart LR
    Mic["MicrophoneAudioCaptureSession"]
    System["SystemAudioCaptureSession<br/>SystemAudioCaptureManager"]
    Source["AudioSourcePipeline<br/>timestamp assignment"]
    Router["AudioFrameRouter"]

    Mic --> Source
    System --> Source
    Source --> Router

    Router -->|"batch mode"| Writer["SegmentedAudioSourceWriter<br/>bounded writer queue"]
    Writer --> Partial["active .partial.caf"]
    Partial --> Finalize["sync + verify + publish"]
    Finalize --> Ready["immutable .caf<br/>SQLite state = ready"]

    Router -->|"live recognition required"| LiveWorker["LiveAudioFrameWorker"]
    LiveWorker --> Recognizer["AudioBufferBridge<br/>SpeechTranscriberService"]
    Recognizer --> Events["TranscriptionEventPipeline"]

    Router -.->|"latest-wins / 約10 Hz"| Meter["AudioLevelMeteringWorker<br/>rebuildable UI projection"]
    Meter -.-> LevelUI["録音パネル<br/>音源別レベルメーター"]

    Events --> Caption["session history + bounded rendering<br/>LiveCaptionStore / TranscriptStore"]
    Events -->|"realtime policy"| StreamWriter["TranscriptPersistenceWriter"]
    StreamWriter --> TranscriptDB[("SQLite<br/>transcript_segments")]

    Ready -->|"after stop and confirmation"| Batch["BatchTranscriptionCoordinator"]
    Batch --> BatchCommit["BatchTranscriptionPersistence<br/>single transaction"]
    BatchCommit --> TranscriptDB
```

### Ownership boundaries

| Boundary | Primary owner | Responsibility |
| --- | --- | --- |
| Physical capture | `MicrophoneAudioCaptureSession`, `SystemAudioCaptureSession`, `SystemAudioCaptureManager` | OS capture lifecycle と raw buffer |
| Timestamp と fan-out | `AudioSourcePipeline`, `AudioFrameRouter` | 音源内で単調な session time を付与し、batch と live へ同期分配 |
| Recording runtime | `RecordingSessionController` | capture、recognition、segmented writer、停止順序の所有 |
| Audio persistence | `SegmentedAudioSourceWriter`, `RecordingAudioStore` | bounded ingestion、segment lifecycle、integrity、reconciliation |
| Progressive recognition | `LiveAudioFrameWorker`, `AudioBufferBridge`, `SpeechTranscriberService` | capture callback 外での変換と逐次認識 |
| Event distribution | `TranscriptionEventPipeline` | durable persistence と bounded UI／optional consumer の分離 |
| Realtime transcript | `TranscriptPersistenceWriter` | 確定イベントの順序、再試行、SQLite transaction |
| Batch transcript | `BatchTranscriptionCoordinator`, `BatchTranscriptionPersistence` | ready CAF の読出し、認識、成功結果の原子的反映 |
| UI projection | `TranscriptStore`, `LiveCaptionStore` | `TranscriptStore` は bounded／再読込可能、ライブ字幕はセッション履歴を差分投影して layout を遅延生成 |

## データと永続化境界

| Data | Owner／location | 受理または更新の意味 | durable になる時点 | 再生成 |
| --- | --- | --- | --- | --- |
| `AVAudioPCMBuffer` | OS capture callback | callback が buffer を渡した | durable ではない | OS から再取得できない |
| `CapturedAudioChunk` | `AudioSourcePipeline`／`AudioFrameRouter` | session-relative timestamp を付与して route 中 | durable ではない | 元 buffer を失うと再生成できない |
| writer queue の `AudioChunk` | `SegmentedAudioSourceWriter` memory | bounded queue が frame を accepted と数えた | durable ではない。overflow は録音失敗 | queue から失うと再生成できない |
| active partial CAF | app-managed recording directory | writer が可変 file へ frame を書いた | まだ published source of truth ではない | startup reconciliation の対象 |
| ready CAF | app-managed recording directory と `recording_audio_segments` | seal、同期、検証、rename、`ready` 更新が完了した | immutable CAF と対応する SQLite state が確定した時点 | 文字起こしを再生成できる |
| Server M4A archive | Server storage と `recording_archives`／同期 receipt | 音源別変換、upload、確定、再取得照合を完了した | checksum と完全な録音集合を Server が確定した時点 | Desktop再取得・WebのGemini処理の入力。Local保持期間の対象外 |
| preview／preview translation | event pipeline と UI store memory | 現在の表示候補を更新した | durable にしない | 後続イベントまたは正本から置換 |
| realtime finalized event | event pipeline／persistence writer memory | UI より先に persistence lane へ受理した | `transcript_segments` の SQLite transaction が commit した時点 | batch 音声がなければ元音声からは再生成不能 |
| batch recognition result | `BatchTranscriptionCoordinator` memory | ready CAF から一式を生成した | transcript rows と batch 完了状態の transaction が commit した時点 | ready CAF が残る間は再生成可能 |
| transcript audio features | batch recognition work item memory | 認識に使った音声から発話区間の RMS、pitch、activity-gate ratio、pitch spread を best effort で集約した | 対応する `transcript_segments` row と batch 完了状態の transaction が commit した時点 | ready CAF が残る間だけ再生成可能 |
| transcript source of truth | SQLite `transcript_segments` | realtime の差分 insert または batch の一式置換 | SQLite commit 完了時 | UI projection を再構築できる |
| recording metadata | SQLite `recording_sessions` ほか | mode、開始／終了、batch 状態、audio progress を更新 | 各 SQLite commit 完了時 | ファイルだけから完全には再生成しない |

### 音声 segment の状態

```mermaid
stateDiagram-v2
    [*] --> recording: partial CAF を作成
    recording --> finalizing: seal + metadata commit
    finalizing --> ready: sync + verify + publish + ready commit
    recording --> failed: write／recovery failure
    finalizing --> failed: integrity／publish failure
    ready --> failed: missing／integrity mismatch
    ready --> purgePending: retention／明示削除
    purgePending --> purged: unlink 確認
```

`ready` は「永続的に保持する」という意味ではなく、検証済みの immutable CAF を正本として読める状態を表す。
確定 protocol、crash recovery、保持・削除の詳細は
[確定手順](../spec/desktop/recording-storage.md#確定手順) を参照する。

Local Workspace の ready CAF は設定保持期間まで維持し、新しい M4A archive を作らない。既存 Local M4A は互換入力として
期限まで読み取れる。Server Workspace の ready CAF は M4A の確定と再取得照合まで保護し、その後だけ削除できる。

## Runtime scenarios

### 録音開始

1. `MeetingPersistenceService.createNew`／`createAppending` が meeting と `recording_sessions` を SQLite transaction で準備する。
2. `TranscriptionSessionPlan` から live recognition、batch recording、streaming persistence の要否を決める。
3. `TranscriptionEventPipeline` を開始し、`RecordingSessionController.prepare` が permission、recognition model、
   batch recording session、音源ごとの runtime を準備する。物理 capture はまだ開始しない。
   マイク権限がなく他の音源がある場合は、マイクを除いて録音し、警告を表示する。マイクだけの場合は開始に失敗する。
4. batch では音源ごとの最初の segment と range consumer を準備し、router に batch consumer を接続する。
5. live recognition が必要な場合は音源ごとの認識器を開始し、router に一つの live worker を接続する。
6. capture session を開始する。すべての必須開始処理が成功した後、UI lifecycle を recording に進める。

録音開始、音源の追加・差し替え、差し替え失敗時の復元では、`RecordingSessionController` が音源ごとの runtime を登録し、
音量メーターを接続してから capture を開始する。開始完了時に recording session と音源の世代を照合し、古い結果が現在の録音に反映されるのを防ぐ。
録音開始に失敗した場合は、開始済み runtime を停止し、作成途中の persistence context を rollback する。

### Capture と fan-out

capture callback ごとに `AudioSourcePipeline.capture` が frame count から session-relative timestamp を計算する。
`AudioFrameRouter.route` は callback ごとの `Task` や MainActor hop を作らず、同じ chunk を有効な consumer へ分配する。

- batch consumer は `SegmentedAudioSourceWriter.appendBuffer` へ同期投入する。
- live consumer は `LiveAudioFrameWorker` へ投入し、format conversion と Speech recognition を callback 外で行う。
- 音量メーターは最新1フレームだけを保持する表示専用workerへ渡し、約10 Hzで音源別レベルを更新する。
  このprojectionは中間値を破棄でき、MainActorや表示処理を録音の保存・認識・停止drainから分離する。
- writer queue が満杯の場合は、その後の受付を閉じて `writeQueueOverflow` を録音失敗として表面化する。
- batch mode の live lane は低遅延の bounded queue であり、正本音声の writer lane とは独立して縮退できる。
- realtime mode は再処理可能な batch 音声を持たないため、live recognition input を lossless に扱う。

### リアルタイム文字起こしと字幕

```mermaid
sequenceDiagram
    participant Speech as Speech recognizer
    participant Pipeline as TranscriptionEventPipeline
    participant Persist as TranscriptPersistenceWriter
    participant DB as SQLite
    participant UI as LiveCaptionStore / TranscriptStore

    Speech->>Pipeline: preview
    Pipeline-->>UI: bounded relay / incremental projection

    Speech->>Pipeline: finalized / translation
    Pipeline->>Persist: persistence ingress before suspension
    Pipeline-->>UI: reloadable projection
    Persist->>DB: ordered batch transaction
    DB-->>Persist: commit
```

`TranscriptionEventPipeline.enqueue` は、確定イベントについて容量不足時だけ durable worker の進行を待ち、
UI / observer の suspension より前に persistence lane への ingress を確定する。
その後に UI と optional observer を処理するため、MainActor または字幕 consumer の停止が SQLite への進行を直接待たせない。

ライブ字幕の音源設定は `LiveCaptionStore` からオーバーレイ payload を作る際の表示フィルタである。既定では
システムオーディオだけを表示し、ユーザーが「マイク入力を含める」を有効にした場合はマイク由来の字幕も表示する。
この設定は録音する音声、逐次認識器への入力、SQLite の正本文字起こしには影響しない。
`LiveCaptionStore` は現在の録音セッションの字幕履歴を停止まで保持する。オーバーレイは差分を最大 5 Hz で反映し、
最新 1〜5 件だけを高さ計測して全履歴の行を遅延生成するため、preview 更新ごとに全件を再投影・layout しない。

`dahlia-mcp` は commit 済みの `transcript_segments` を別プロセスで読み、MCP Events として配信する
（[ライブイベント](../spec/desktop/local-mcp-and-projects.md#ライブイベント)）。録音・認識・保存の経路には何も足さず、配信を待たせない。

preview は保存しない。finalized segment と確定 translation は `TranscriptPersistenceWriter` が順序を保ち、
SQLite failure 時は actor 内に保持して backoff 付きで再試行する。process が終了すれば memory backlog は失われ得るため、
durable の境界は ingress ではなく SQLite commit である。

ライブ字幕翻訳は字幕オーバーレイの表示とは独立した設定である。リアルタイム文字起こしではオーバーレイが無効でも、
翻訳が有効なら確定 translation を正本文字起こしと同じ persistence lane から SQLite へ保存する。

### バッチ文字起こしと字幕

batch mode では、ライブ初版または字幕を有効にすると録音中の逐次認識を追加する。ライブ初版 ON では確定発話を保存し、字幕だけなら
`TranscriptPersistencePolicy.deferred` により正本文字起こしとして保存しない。逐次認識が失敗しても audio recording が
継続可能なら、ライブ機能を縮退して停止後の batch transcription を維持する。

録音中のライブ字幕にはライブ字幕翻訳設定を適用するが、停止後に生成する batch の正本文字起こしは翻訳しない。

停止後、ユーザーの確認を経て `BatchTranscriptionCoordinator` が session を queue へ登録する。

```mermaid
sequenceDiagram
    participant Audio as RecordingAudioStore
    participant Batch as BatchTranscriptionCoordinator
    participant Speech as Batch speech recognizer
    participant Features as Audio feature analyzer
    participant DB as SQLite

    Batch->>Audio: ready segments の read plan
    Audio-->>Batch: verified immutable CAF + locale ranges
    Batch->>Speech: source / locale ごとの transcription run
    Speech-->>Batch: complete segment set
    Batch->>Features: recognition range + prepared audio / logical slices
    Features-->>Batch: optional per-segment numeric features
    Batch->>DB: session の旧 transcript を置換し、batchCompletedAt と meeting status を更新
    DB-->>Batch: single transaction commit
```

固定言語では、同一音源、同一形式、同一 locale で session time が連続する verified CAF range を一つの論理 run として
同じ `SpeechAnalyzer` へ順次供給する。ready CAF 自体は結合または変更せず、入力は一 buffer ずつ遅延読出しする。
自動判定では各 CAF の言語を個別に判定した後、固定言語と同じ条件を満たす同一判定 locale の連続 CAF を
一つの論理 run として認識する。

各 Apple Speech 解析には無進捗 watchdog を設ける。解析開始、論理 run 内の CAF slice 消費、認識結果の受信を進捗とし、
解析開始時に固定した設定時間（1／2／3分、既定1分）進捗がなければ `SpeechAnalyzer` をキャンセルして失敗として保存する。
これは総処理時間の上限ではない。ready CAF は保持し、起動時は音声整合性の復旧だけを行って batch recognition を自動再開しない。
前プロセスで queued／running だった処理は中断状態へ移し、ユーザーはミーティング詳細または未処理録音一覧から
保持音声を明示的に再処理できる。複数の batch recognition は一つずつ直列実行する。
再試行成功後も、現在の保存期間を recording session の `endedAt` と `batchCompletedAt` の遅い方から計算して削除対象を判定する。期限を過ぎていれば、
既存の purge state machine で音声を削除する。

認識途中の結果は正本へ部分反映しない。成功した全結果を `BatchTranscriptionPersistence.complete` が一つの transaction で
反映する。再文字起こし中は以前の成功結果を利用でき、新しい一式が成功した時だけ置き換える。

各 recognition work item は、認識直後かつ一時的な prepared audio または logical CAF slices が有効な間に、
確定区間ごとの軽量な音声特徴量を一回の走査で集約する。特徴量は補助データであり、抽出失敗は文字起こし完了、
既存の retry policy、音声 purge を妨げず、その区間または work item の値を `NULL` として保存する。
version 1 の `audioVoicedFrameRatio` は pitch 検出率ではなく、全分析 frame に占める activity gate 通過 frame の比率を表す。
音量は RMS dBFS の相対値であり、OS の処理や音源ごとの gain が異なるため microphone と system の間では比較せず、
同一 recording session・同一音源内の参考値として扱う。リアルタイム文字起こしでは音声特徴量を生成しない。

### 正常停止

```mermaid
sequenceDiagram
    participant UI as RecordingStore
    participant Controller as RecordingSessionController
    participant Capture as Capture sessions
    participant Router as AudioFrameRouter
    participant Recognition as Recognition sessions
    participant Audio as Batch recording
    participant Pipeline as TranscriptionEventPipeline
    participant Persist as MeetingPersistenceService

    UI->>Controller: stop
    Controller->>Capture: stop new callbacks
    Controller->>Router: remove consumers + waitUntilIdle
    Controller->>Recognition: finish accepted live input
    Controller->>Audio: finish writers + finalize segments
    Controller-->>UI: StopResult
    UI->>Pipeline: finish UI and persistence lanes
    UI->>Persist: flush transcript + finalize recording session
    UI->>Controller: completeStop
```

この順序により、capture 停止前に受理した callback、router、recognition、audio writer、transcript persistence を
それぞれの owner が drain する。batch transcription の enqueue はこの停止処理に含めず、音声確定とユーザー確認の後に行う。
アプリ終了時はこの録音停止と永続化を待ち、進行中の batch recognition をキャンセルして中断状態を保存してから終了する。
文字起こしの永続化を完了できない場合は終了を承認せず、エラーを表示して保存の再試行を可能にする。

システム音声の録音とエコー除去の参照用に使う Process Tap は、他のアプリの音声再生を待たずに取得を開始する。
AUHAL から AEC／変換キューへの PCM 受け渡しは、処理中を含め 64 buffer／8 MiB を上限とする。
上限超過と最初の render 失敗は音源の failure として通知し、受理済み buffer は drain する。
停止操作と failure 通知が競合しても最初の capture error を保持し、drain 後の停止結果へ返す。
キャプチャ資源の破棄後も完了結果を次の取得開始まで保持し、遅れて来た停止操作にも同じ失敗を返す。
デフォルト出力デバイスまたは Tap のフォーマットが変わった場合は、音源を停止して通知する。
録音範囲の途中へ再開後の PCM を継ぎ足さず、他方の音源は継続する。AEC 参照 Tap だけの停止は既存の raw microphone 縮退へ進む。

## Failure と recovery

| Failure | Preserved behavior | Surface／recovery |
| --- | --- | --- |
| MainActor／UI の一時停止 | accepted audio と realtime persistence lane は UI を待たず進む | UI は解放後に SQLite または bounded projection から catch up |
| audio writer queue overflow | silent drop を行わず、それ以前の ready segment を保持 | recording error。新規 buffer 受付を閉じる |
| live recognition failure in realtime | 正本文字起こしを継続できない | fatal runtime failure として停止へ進む |
| live recognition failure in batch | audio writer が健全なら正本音声を継続 | ライブ初版／字幕を縮退し、停止後 batch を維持 |
| realtime SQLite failure | pending event と順序を writer actor 内で保持 | exponential backoff。停止時にも flush failure を返す |
| batch recognition failure／アプリ終了による中断 | 旧成功 transcript と ready audio を保持 | failure／interrupted state を保存し、手動再試行を待つ |
| Apple Speech の無進捗停止 | 旧成功 transcript と ready audio を保持 | 待機時間を含む専用 failure state を保存し、自動再試行せず手動再試行を待つ |
| batch audio feature extraction failure | 認識済み transcript と現在の録音保存期間を維持 | sanitized error を報告し、該当 feature columns を `NULL` にする |
| crash 中の partial／finalizing CAF | 既存 ready segment を変更しない | startup reconciler が DB state と file を照合 |
| ready CAF の missing／mismatch | 自動再作成、上書き、削除をしない | `failed` と reconciliation issue を記録 |

realtime transcript の ingress と retry backlog は、それぞれ 4,096 event / UTF-8 text 8 MiB とする。
単一の巨大 event は単独で受け付け、本文を捨てずに保存する。満杯時は producer を待たせ、音声 writer は独立して進む。
停止は受付待機を含めて drain する。予算と停止契約は [実行コンテキスト](../spec/desktop/concurrency-and-projection.md#確定イベントの-backlog) を参照する。

## 実装を追う

| Question | Start here |
| --- | --- |
| どの組み合わせで recognition／recording を作るか | [`TranscriptionSessionPlan`](../../apps/macos/Sources/DahliaFoundation/TranscriptionSessionPlan.swift) |
| capture buffer をどこへ分配するか | [`AudioSourcePipeline`](../../apps/macos/Sources/DahliaCapture/Audio/AudioSourcePipeline.swift)、[`AudioFrameRouter`](../../apps/macos/Sources/DahliaCapture/Audio/AudioFrameRouter.swift) |
| audio queue と segment rotation はどう動くか | [`SegmentedAudioSourceWriter`](../../apps/macos/Sources/DahliaCapture/Audio/SegmentedAudioSourceWriter.swift) |
| segment をいつ ready にするか | [`RecordingAudioStore`](../../apps/macos/Sources/DahliaRecordingWorkflow/RecordingAudioStore.swift) |
| capture／recognition／writer の lifecycle を誰が所有するか | [`RecordingSessionController`](../../apps/macos/Sources/DahliaCapture/Services/RecordingSessionController.swift) |
| UI と persistence をどう分離するか | [`TranscriptionEventPipeline`](../../apps/macos/Sources/DahliaCapture/Services/TranscriptionEventPipeline.swift) |
| realtime transcript をいつ commit するか | [`TranscriptPersistenceWriter`](../../apps/macos/Sources/DahliaRecordingWorkflow/TranscriptPersistenceWriter.swift) |
| batch transcript をいつ一式反映するか | [`BatchTranscriptionCoordinator`](../../apps/macos/Sources/DahliaRecordingWorkflow/BatchTranscriptionCoordinator.swift)、[`BatchTranscriptionPersistence`](../../apps/macos/Sources/DahliaRecordingWorkflow/Persistence/BatchTranscriptionPersistence.swift) |

## 文書の更新条件

次を変更する場合は、同じ変更でこの文書を更新する。

- `TranscriptionSessionPlan` の mode／live capability 導出
- capture frame の consumer、queue policy、overflow behavior
- audio segment の状態、publish、recovery、durability boundary
- `TranscriptionEvent` の保存対象または UI projection 分離
- realtime／batch transcript の transaction boundary
- 正常停止時の受付停止と drain 順序

実装規約や検証コマンドは `AGENTS.md` に置き、この文書へ複製しない。新しい契約はテーマ別の仕様に書き、理由は commit と pull request に残す。
この文書には採用後の現在フローだけを反映する。

## Transcript versions

Server は `transcripts` と `transcript_segments` に各版の全文を保持する。Desktop の `transcripts` は最新の生成情報だけを保持し、既存の segment/body table は最新本文だけを保持する。履歴番号 `version` と同期用 `syncRevision` は別の値とする。

ライブ (`apple-speech-live`) は開始時に版を確保し、同じモデルの既存本文を引き継ぐ。確定 segment をその版へ追記し、生成終了を確認した日時だけを `endedAt` に記録する。明示キャンセルも終了確認に含む。異常終了からの復旧では終了日時を推測しない。バッチ (`apple-speech`) の同モデル追加録音は追加音声だけを認識し、既存本文と結合した全文を新しい版として保存する。Desktopの明示的な再文字起こしは、保持中のCAFまたは再取得したM4Aの完全な集合を区間別自動判定とApple Speechで処理する。Webからの明示的な再文字起こしは完全なM4A集合をServerのGeminiで処理する。全処理成功時だけ本文・生成情報・完了状態・送信 snapshot を同じ transaction で確定し、要約は変更しない。失敗・キャンセルでは旧本文と要約を保持する。

音声を保存しない旧ライブ録音や保持期限切れが含まれる場合、全文再生成は利用不可とし、部分結果で旧本文を置換しない。Server の Gemini 生成は metadata の各 run に元録音の番号・ソース・チェックサムを記録する。Desktop の run は内部録音 session ID を記録する。開始時と保存transaction内で完全な対象録音集合を確認する。WebおよびDesktopのアーカイブ再取得にはアップロード完了が必要であり、手元に完全な音声があればDesktopの再文字起こしはそれを使える。

Webから開始したServerの生成が実行中または成功済みなら、通信・結果同期の再試行は同じ job ID を再開する。Server が失敗・キャンセル済みの場合だけ新しい試行を作る。 Desktop の再試行は前の Task の終了処理を待ってから永続状態を再開し、同じ ID の遅延したキャンセル処理と競合させない。過去のキャンセルはその試行の遅延結果を拒否するが、後続の新しい処理が保存済み音声を利用することは妨げない。

ローカル要約の適用済み状態と適用後の本文は、要約保存と同じ transaction で処理状態へ記録する。書き出し失敗からの再試行は生成済み結果を使い、現在の本文が一致するときだけ書き出しを再開する。要約本文・タグ・送信イベントの再保存は行わない。 要約保存時点では処理を saving に保ち、指定した書き出しが完了してから succeeded にする。書き出し失敗は failed として保存し、再起動後も再試行できる。

失敗またはキャンセル済みの処理の通知を閉じた場合は、処理状態とエラーを保持したまま非表示状態を保存し、次回起動時には通知を復元しない。明示的な再試行では非表示状態を解除し、新しい失敗は再び通知する。非表示状態の保存を確認できなければ通知を残し、エラーを表示する。会議の文字起こし状態バナーは、未解決の失敗と再試行操作を示す別の表示として維持する。通知を閉じても録音音声・文字起こしや失敗・キャンセル状態を破棄しない。

Segment の `startedAt` / `endedAt` は発話の絶対日時であり、ライブ・バッチとも従来の時刻を維持する。バッチは元の録音開始日時に対象区間の offset と認識結果の相対秒数を加算する。`createdAt` は確定 segment を生成した絶対日時で、発話時刻や Server 受信時刻ではない。再送・別版へのコピーでは維持し、再文字起こしでは新しい日時を記録する。未確定 preview はメモリだけに置き、保存する segment に `isConfirmed` は持たせない。

既存 Desktop segment の `createdAt` は合意したミーティング終了時刻で補完する。終了済み録音 session の最後の `endedAt` を優先し、なければ録音開始と duration から求める。未終了 session がある場合や終了時刻が不明な場合は NULL のままにする。元の発話時刻、session 対応、累積 offset、録音データ、本文、未送信操作を保全する前進 migration とする。

Transcript の `status` は保存しない。`endedAt` があれば `ended`、それ以外は最新の既知の segment `createdAt` から5分以内（境界を含む）を `active`、それより後を `inactive`、作成日時がなければ `unknown` とする。5分は通常の発話間隔や送信遅延を許容する活動推定の窓で、[共通定義](../../apps/macos/Sources/DahliaFoundation/Resources/TranscriptPolicy.json)を Server / Web / Desktop で使う。 Server / Web は配布内の `apps/server/src/sync/transcript-policy.json` を読み、Desktop resource との一致をテストする。終了は成功を、活動推定は録音・接続の継続や異常終了を意味しない。Web は時刻境界でも表示を再計算し、Desktop / MCP は読み取り時に再計算する。
