# Zoom スクリーンキャプチャ防止機能との共存：音声キャプチャの非 ScreenCaptureKit 化

対象: macOS アプリ（`apps/macos`）の音声キャプチャ（`DahliaCapture`）、権限モデル・UI（`DahliaUI`、`DahliaFoundation`）、`Resources/Info.plist`、ドキュメント・同梱スキル。
Server、Private Web、Electron alpha、Desktop v2（既に Core Audio Tap 方針）、Local MCP（`dahlia-mcp`）は変えない。
状態: 段階 1〜4 を候補 B（入力専用 AUHAL＋Core Audio Process Tap、音声パスから ScreenCaptureKit を完全撤去）で実装・自動検証済み（2026-12-10）。実機検証（Zoom Prevent screen capture・Microsoft Teams 共存・Bluetooth・AEC3 品質・権限移行）が残る。

## 背景と観測された事象

2026-12-08 の `#jp-dahlia` スレッドで報告された事象：

- 社内イネーブルメントの Zoom ミーティング参加中、Zoom の **Prevent screen capture of meeting content**（スクリーンレコーディング無効化機能）が発動し、Zoom の画面全体が単色のグレーで覆われ閲覧不能になった。
- ユーザーはスクリーンショット不要で録音・文字起こし・要約だけを使いたかったが、Dahlia のスクリーンショット取得対象を **「未設定（`.none`）」** にしてもグレー化は解消しなかった。
- macOS 標準の `Shift + Command + 4` による手動スクリーンショットは撮影できた。
- 起動順序によって挙動に大きな差が出た：
  - **パターン A（Zoom 先行）**: Zoom 入室済みの状態で Dahlia 録音を開始 → 録音中のみグレー化、録音停止すると元通り見えるようになる。
  - **パターン B（Dahlia 先行）**: Dahlia 録音開始（画面未設定）→ Zoom 起動・入室 → グレー化。その後 **Dahlia の録音を停止しても、Dahlia を終了して Zoom を再起動・再入室してもグレーが解除されず、OS 再起動でようやく回復** した。

## 調査結果

### 1. 直接原因の仮説：スクリーンショット未設定でも音声録音が `SCStream` を最大 2 本起動している

コードベースを確認した結果、`ScreenshotCaptureSource == .none` では `ScreenshotCaptureStore.syncAutomaticScreenshotCaptureState()` が `AutomaticScreenshotCaptureService` を起動しない。それにもかかわらず録音中のみグレー化した（パターン A）ことから、**音声キャプチャ自体が全面的に `ScreenCaptureKit`（`SCStream`）に依存していること** が引き金になっている可能性が極めて高い。

| コンポーネント | 実装箇所 | 起動条件 | `SCStream` の構成 |
| --- | --- | --- | --- |
| システム音声録音 | `SystemAudioCaptureManager.startCapture(targetFormat:)` / `makeConfiguration()` | システム音声 ON の録音中 | `SCContentFilter(display:excludingWindows:)`、`width=2, height=2, 1fps`、`capturesAudio=true` |
| マイク録音（＋AEC 参照） | `ScreenCaptureMicrophoneManager.startCapture(...)` / `streamConfiguration(...)` | マイク ON の録音中（およびマイクテスト中） | 同上のディスプレイ対象 `SCContentFilter`、`width=2, height=2, 1fps`、`captureMicrophone=true`。内蔵マイク等 AEC 有効時はさらに `capturesAudio=true` でシステム音声を二重取得 |
| 自動スクリーンショット | `AutomaticScreenshotCaptureService.startStream(generation:)` | `screenshotCaptureSource != .none` の録音中のみ | 選択ディスプレイまたはウィンドウ対象の `SCStream`（320px 縮小・4fps）＋ `SCScreenshotManager.captureScreenshot` |

- 音声用の 2 本は `.screen` 出力を `addStreamOutput` していないが、`SCContentFilter(display:excludingWindows:)` でディスプレイ全体を対象に `SCStream` を開始しているため、macOS の画面収録サブシステムからはアクティブな画面キャプチャストリームとして扱われる。
- 付随して、非録音時にも以下の `ScreenCaptureKit` 呼び出しが存在する：
  - `RecordingStatusBar`（`screenSourceMenu` の `.onAppear` / `.onHover`）および `MenuBarRecordingControls`（`.onAppear`）が `ScreenshotCaptureStore.refreshAvailableWindows()` → `SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)` を呼んでいる。
  - `DefaultAudioCaptureSessionFactory.requestPermission(for:)` は `.microphone`・`.system` いずれの録音開始でも `SystemAudioCaptureManager.requestPermission()`（`SCShareableContent` 呼び出し）を必須としている。

### 2. Zoom 側の仕様（確認済み事実と観測からの推定の切り分け）

- **Zoom 公式ドキュメント（KB0088620）で確認できる事実**:
  - Zoom Workplace 6.7.0 以降の「Prevent screen capture of meeting content」を有効にすると、会議ウィンドウや共有画面の内容がスクリーンショットおよびサードパーティ製キャプチャツールから保護される。
  - 外部 DisplayLink モニター接続時には、システムレベルの挙動として Zoom のミーティングウィンドウ自体がグレーになることがあると明記されている。
- **Slack の観測からの推定（段階 0 で裏付けが必要）**:
  - パターン A で「Dahlia の録音開始で Zoom の画面自体がグレーになり、録音停止で元に戻った」ことから、Zoom 側がアクティブな `SCStream`（またはそれに伴う OS の画面キャプチャ状態）を DisplayLink と同様に保護対象トリガーとして扱っている可能性が高い。
  - パターン B（Dahlia 停止・終了＋Zoom 再起動後も OS 再起動まで復帰せず）については、Dahlia 側の停止処理（`SystemAudioCaptureManager.stopCaptureAndWait()`、`ScreenCaptureMicrophoneManager.stopCaptureAndWait()`、`RecordingSessionController.stop()`）に明らかなプロセス内リークは見当たらないものの、**原因は未確定** である。段階 0 でプロセス残存・OS の画面収録インジケータ・ログ・OS 再起動以外の復旧手段を切り分ける。
- `Shift + Command + 4` は macOS 標準ツールであり常時開く `SCStream` とは挙動が異なる。自動スクリーンショットを単発 `SCScreenshotManager` に戻す案だけでは、**音声側が `SCStream` を使い続ける限り問題は解決しない**。

### 3. 過去の経緯と絶対に守るべき制約（PR #158）

- 2026-07-23 の PR #158（commit `e8bfa6f36`, *Adopt ScreenCaptureKit microphone capture with AEC*）でマイク取得まで `ScreenCaptureKit` に全面移行した理由は、**旧 `AVAudioEngine` + `VoiceProcessingIO`（VPIO）が Microsoft Teams のマイク入力を停止させる競合** を起こしたためである。
- この制約は現在も維持する：
  1. **VPIO（`VoiceProcessingIO`）は再導入しない。**
  2. **非 `ScreenCaptureKit` のマイク取得は Microsoft Teams との同時通話で実機検証を必須とする。**
  3. 既存の自前エコー除去（`Vendor/DahliaAEC3` / `WebRTCAEC3Processor` / `MicrophoneCaptureBufferProcessor`）をそのまま活かし、内蔵マイク使用時のスピーカー回り込み除去品質を落とさない。

### 4. macOS 26 前提と既存資産

- `Package.swift` / `Resources/Info.plist` ともに最小対象 OS は **macOS 26.0**。OS バージョン分岐なしで macOS 14.2 以降の **Core Audio Process Taps（`CATapDescription` + `AudioHardwareCreateProcessTap`）** を利用できる。
- Core Audio Process Tap は映像を一切扱わないオーディオ専用 API であり、TCC 権限も画面収録（`ScreenCapture`）とは独立した **「システムオーディオ録音のみ」（`AudioCapture` / `NSAudioCaptureUsageDescription`）** を使用する。
- `apps/macos/Sources/DahliaCapture/Audio/` には既に `AudioProcessObjectQueries`（`kAudioHardwarePropertyProcessObjectList` / `kAudioProcessPropertyPID` 等）と `AudioCaptureManager` デバイス照会拡張があり、自プロセス除外やデバイス解決の土台が揃っている。

## 暫定対応（本対応リリースまでの運用案内）

本対応は音声キャプチャ基盤の差し替えとなるため、リリースまでの間は以下を利用者向け案内とする：

- Zoom の「Prevent screen capture of meeting content」が有効な会議では、スクリーンショット対象を「未設定」にしても本対応が出るまで Dahlia での録音は併用できない（画面がグレー化する）。
- パターン B（Dahlia 録音中に Zoom を起動してグレーが固定化した状態）を踏んでしまった場合の復旧手順は、段階 0-A の切り分け結果で OS 再起動より軽い方法（Zoom のログアウト／再ログイン等）が見つかればそれを案内し、見つからなければ OS 再起動を案内する。

## 対応方針の比較

| 方針 | 概要 | Zoom グレー化への効果 | 採否・理由 |
| --- | --- | --- | --- |
| **案 1: 音声キャプチャの完全非 `ScreenCaptureKit` 化** | システム音声を **Core Audio Process Tap**、マイクを **非 VPIO の Core Audio / AVFoundation 入力** へ移行し、`ScreenCaptureKit` をスクリーンショット専用に分離する | **根本解決**（スクショ未設定なら `SCStream` が 0 本になり、画面収録権限も不要） | **採用（本命）**。ただし着手前に段階 0 で仮説と Teams 共存を必ず実機確認する |
| 案 2: 仮想オーディオデバイス等での運用回避 | BlackHole 等へ Zoom 出力を流しマイクとして録る | 現行マイクも `SCStream` を使うため **単独では回避不能** | 却下。利用者負担も大きい |
| 案 3: 自動スクショのみ単発キャプチャへ変更 | `AutomaticScreenshotCaptureService` から常時 `SCStream` を外す | **単独では効果なし**（画面未設定で再現済み） | 本件スコープ外。保護対象画面のスクショ迂回は Zoom のセキュリティ機能と衝突するため狙わない |

## 実装計画

録音と文字起こしの保全（`PRODUCT.md` T3）に直結するため、**段階 0（事前実験＋実機 PoC）を Go / No-Go ゲート** として先に通過させてから本実装に入る。

### 段階 0：事前実験と実機 PoC（Go / No-Go ゲート）

#### 0-A. ゼロコード事前実験（現行 Dahlia＋OS 標準ツールでの仮説裏付け・パターン B 切り分け）

コードを書く前に、保護が有効な Zoom ミーティングに対して以下を確認する：

| # | 実験内容 | 確かめたいこと | 結果（実施後に記入） |
| --- | --- | --- | --- |
| 1 | 現行 Dahlia で **マイク単独録音**（システム音声 OFF、外部マイク等で AEC OFF） | `.audio` を持たない `SCStream` 1 本だけでグレー化するか | 未実施 |
| 2 | 現行 Dahlia で **システム音声単独録音**（マイク OFF） | システム音声用 `SCStream` 1 本だけでグレー化するか | 未実施 |
| 3 | QuickTime Player「新規オーディオ収録」（ScreenCaptureKit 不使用のマイク録音） | 非 SCK 音声録音でグレー化しないこと | 未実施 |
| 4 | 非録音状態で録音パネルの「画面」メニューにホバー／開く（`refreshAvailableWindows()` → `SCShareableContent`） | `SCStream` なしの `SCShareableContent` 単体呼び出しでグレー化しないか | 未実施 |
| 5 | パターン B 再現時の状態確認：① `ps` で Dahlia プロセス残存有無、② コントロールセンターの画面収録インジケータ有無、③ `log stream --predicate 'subsystem BEGINSWITH "com.apple.ScreenCaptureKit"'`、④ OS 再起動以外の復旧可否（Zoom ログアウト／再ログイン等） | パターン B の真因特定と、OS 再起動より軽い暫定復旧手順の有無 | 未実施 |

#### 0-B. 最小実装 PoC（署名済み `.app` で実施）

最小の実験ビルドで以下 4 点を実機確認する。ここで仮説が崩れた場合は本実装へ進まず方針を見直す。

1. **Zoom Prevent screen capture との共存（最重要）**
   - Core Audio Process Tap（システム音声）＋非 SCK マイクで録音したとき、**パターン A（Zoom 先行）・パターン B（Dahlia 先行）の両方で Zoom 画面がグレー化せず、音声が正常に録れること**。
2. **マイク取得方式と AEC 時刻同期の候補比較（Teams 共存・PR #158 回帰防止）**
   - 以下の候補を、内蔵マイク・外部 USB マイク・Bluetooth（AirPods 等）の 3 系統で Microsoft Teams 通話中（開始／停止／継続）に実機比較し、Teams のマイク入力を停止・劣化させない方式を確定する：
     - **候補 A: マイクデバイス＋Process Tap を同一の private Aggregate Device に組み込み、1 つの IOProc で両方を受け取る**
       - 利点: Core Audio の drift compensation が使え、単一クロック・単一コールバックで `WebRTCAEC3Processor` の `updateStreamDelay` 前提を崩しにくい。
       - 検証点・設計コスト:
         - マイクデバイスを Aggregate Device に組み込んだ際に Teams のマイクや Bluetooth HFP に干渉しないか。
         - 現行は `DefaultAudioCaptureSessionFactory` が `MicrophoneAudioCaptureSession` と `SystemAudioCaptureSession` を別々に生成し、`RecordingSessionController.setSource` は「対象音源だけを追加・削除・置換し、他音源の capture は継続する」契約である。両音源が同じ Aggregate Device / IOProc を共有すると、片方 OFF・マイク差し替え・AEC バイパス時に共有 IOProc を止めて他方の録音まで中断する回帰が起き得る。採用する場合は、`RecordingSessionController` 配下で物理 runtime の所有者・音源別の購読解除・最後の利用終了時の破棄・開始失敗時の rollback を明示設計する必要がある（事前の汎用ハブ導入ではなく、候補 A の設計コストとして候補 B/C と比較する）。
     - **候補 B: 入力専用 `AUHAL`（`kAudioUnitSubType_HALOutput`, Input=1 / Output=0）＋別 Aggregate Device の Process Tap**
       - 利点: マイク側に出力も Aggregate Device も作らず、ハードウェアフォーマットも一切書き換えない純粋な読み取り専用クライアントにできる。音源ごとのライフサイクル独立性（`setSource` の追加・削除・置換契約）もそのまま保ちやすい。`AudioTimeStamp.mHostTime` で共通クロックの `CMTime` を作れる。
       - 検証点: マイクと Tap の別クロック間でのドリフトが `WebRTCAEC3Processor` の ERLE・遅延推定に与える影響。
     - **候補 C: `AVCaptureSession` + `AVCaptureAudioDataOutput`（または非 VPIO の素の `AVAudioEngine.inputNode`）＋Process Tap**
       - 候補 A・B で問題が出た場合の代替。`AVCaptureAudioDataOutput` は `CMSampleBuffer`（`presentationTimeStamp` 付き）がそのまま届く。
3. **WebRTC AEC3 の消去品質**
   - 内蔵スピーカー＋内蔵マイクで現行と同等以上の ERLE・遅延推定・文字起こし品質が得られること。
4. **Core Audio Process Tap の macOS 26 挙動と権限移行**
   - TCC `AudioCapture` 未許可／拒否時の実挙動（エラーコードが返るか、無音バッファになるか）と初回プロンプト表示タイミング。
   - **旧版 → 新版のアップグレード移行挙動（権限リセットなし）**: 同じ署名 identity・bundle ID のまま、画面収録が「許可済み」「未許可」「拒否済み」の各状態から新版へ移行した際、`AudioCapture` の許可ダイアログが出るか／既存許可が引き継がれるか（録音・マイク診断・権限設定画面の挙動を確認）。
   - Tap を 2 本立てる場合（システム音声録音用＋マイク AEC 参照用）に問題が出るか（候補 B/C 採用時）。
   - 録音中のデフォルト出力デバイス切替（内蔵スピーカー ↔ AirPods ↔ 外部モニター）時の挙動。
   - 自プロセス除外（`CATapDescription(stereoGlobalTapButExcludeProcesses:)`）の動作。

### 段階 1：Core Audio Process Tap によるシステム音声キャプチャ基盤

- `Resources/Info.plist` に `NSAudioCaptureUsageDescription` を追加する。
- Core Audio Process Tap ベースのシステム音声キャプチャを `DahliaCapture` に実装し、`SystemAudioCaptureManager` の `SCStream` 実装を置き換える：
  - `AudioProcessObjectQueries` で自プロセス（`getpid()`）の `AudioObjectID` を解決し、`CATapDescription(stereoGlobalTapButExcludeProcesses:)` を作成する（`isPrivate = true`, `muteBehavior = .unmuted`）。
  - デフォルト出力デバイス（`kAudioHardwarePropertyDefaultOutputDevice`）の UID を `kAudioAggregateDeviceMainSubDeviceKey` に据えたプライベート Aggregate Device（`kAudioAggregateDeviceIsPrivateKey: true`, `kAudioAggregateDeviceTapListKey` に `kAudioSubTapDriftCompensationKey: true`）を構築し、IOProc から PCM と host time を受け取る。
  - **停止順序の厳守**: `AudioDeviceStop` → `AudioDeviceDestroyIOProcID` → `AudioHardwareDestroyAggregateDevice` → `AudioHardwareDestroyProcessTap`。既存の世代管理（`SystemAudioCaptureLifecycle`）と serial callback queue drain（`SystemAudioCallbackQueue`）を維持し、callback 内で MainActor hop や `Task` 生成をしない。
  - **出力デバイス／フォーマット変更**: フォーマットは各 IOProc の decode 境界で検証し、開始時から変化した場合は音源停止を通知する。デフォルト出力変更も Tap の受付を閉じて音源停止を通知し、再開音声を旧範囲へ連結しない。システム音声の再有効化で新しい範囲を開始でき、他方のマイクは継続する。AEC 参照用 Tap の停止は既存の raw 縮退で通知する。
  - **音源ライフサイクル境界と Tap 共有の判断**:
    - 候補 A を採用する場合: 共有 Aggregate Device の所有者を明確にし、音源単位の接続解除（`removeSource`）・マイク差し替え（`replaceSource`）・AEC バイパスで他方音源の録音を中断せず、最後の利用終了時だけ破棄、開始失敗時は rollback する。
    - 候補 B/C を採用する場合: まずは音源ごとに独立した Tap で `setSource` の独立契約を維持し、段階 0-B で 2 本立てに問題が出た場合のみ共有化する。
  - **TCC `AudioCapture` 拒否時の扱い**: 段階 0-B で確認した実際の OS 挙動に応じて実装を決める。録音音源としてシステム音声を選んだ場合の拒否と、マイク AEC 参照のみでの取得失敗は分けて扱う（段階 3 の権限契約に従う）。

### 段階 2：マイク取得の非 `ScreenCaptureKit` 化と AEC3 接続

- 段階 0-B で選定した非 VPIO バックエンドでマイクキャプチャを実装し、`ScreenCaptureMicrophoneManager` を置き換える。
  - ハードウェアフォーマットは変更せず現在フォーマットのまま受信し、専用シリアルキュー上で `AVAudioConverter` 変換する。
  - 録音中のデバイス切断／システムデフォルト変更時は既存の異常停止または再構成経路へ確実につなぐ。
- マイク PCM とシステム音声参照（共通 host time ベースの `CMTime` 付き）を、既存の `MicrophoneCaptureBufferProcessor` と `WebRTCAEC3Processor` の同一シリアルキュー契約へ接続する（`ScreenCaptureAudioBuffer` は実装に即した名称へ整理）。
  - 既存の 100ms 整列、遅延ヒント計算（`updateStreamDelay`）、参照欠落時の raw バイパス、統計記録を維持する。
- `MicrophoneRecognitionTestSession`（診断・テスト画面）も新バックエンドへ切り替え、`MicrophoneCaptureDiagnosticStage` と `L10n+Debug` の文言を更新する。

### 段階 3：権限モデル・UI・不要な `SCShareableContent` 呼び出しの整理

- **権限を 3 系統に分離し、音源別の許可・拒否契約を明確にする**:
  1. **マイク（`NSMicrophoneUsageDescription`）**: マイク録音時のみ要求。
  2. **システム音声（`NSAudioCaptureUsageDescription` / TCC `AudioCapture`）**: システム音声録音、またはマイク AEC 有効時の参照取得で使用。
  3. **画面収録（`NSScreenCaptureUsageDescription` / TCC `ScreenCapture`）**: **スクリーンショット機能を使うときだけ** 要求。`DefaultAudioCaptureSessionFactory.requestPermission(for:)` から画面収録権限チェックを外す。
- **権限チェックの位置と拒否マトリクス（既存フォールバック契約の維持）**:
  - `DefaultAudioCaptureSessionFactory.requestPermission(for:)` は `RecordingAudioSource` のみを受け取り選択デバイスや AEC 設定を知らないため、`.microphone` で `AudioCapture` を必須チェックとして先に throw しない（ここで拒否すると AEC OFF の外部マイクにも不要な権限を要求し、AEC ON 時の既存 raw 縮退にも到達できなくなる）。
  - 音源ごとの期待挙動：
    - **マイク単独（AEC OFF、例: 外部マイク既定）**: マイク権限のみで開始できる（`AudioCapture` 不要）。
    - **マイク単独（AEC ON、例: 内蔵マイク）**: `AudioCapture` 拒否や参照取得不可の場合、既存の `MicrophoneAudioCaptureSession.start()`（raw 再試行）および `MicrophoneCaptureBufferProcessor.handleSystemAudioFailure()`（警告付き raw バイパス）の契約どおり **raw マイク＋警告へ縮退** し、録音を止めない。
    - **システム音声を含む録音**: 録音音源としてのシステム音声で `AudioCapture` が拒否された場合の扱い（エラーとして開始失敗にするか、段階 0-B で無音になる場合の警告方針）は、段階 0-B の実挙動確認後に確定する。
- **`Resources/Info.plist` の `NSScreenCaptureUsageDescription` を書き換える**:
  - 現行の文言「システム音声をリアルタイムで文字起こしするために画面収録の許可が必要です。音声のみを使用し、画面の映像は記録しません。」はスクリーンショット専用化後に事実と反するため、スクリーンショット取得用途の説明へ書き換える。
- **非スクショ時の不要な `SCShareableContent` 呼び出しを排除する**:
  - `ScreenshotCaptureStore.refreshAvailableWindows()`（`RecordingStatusBar` の `.onAppear` / `.onHover` や `MenuBarRecordingControls` の `.onAppear` から呼ばれる）を、既存の `CGWindowListCopyWindowInfo` ベース（`ScreenshotWindowOption.Snapshot.onScreen()`）へ切り替えるか、画面収録権限が許可済みかつメニュー操作時のみに限定する（段階 0-A の実験 #4 の結果で確定する。なお `CGWindowListCopyWindowInfo` でも他アプリのウィンドウタイトル `kCGWindowName` 取得には画面収録権限が関わるため、未許可時の空一覧表示と権限案内も整合させる）。
- **設定 UI とアップグレード移行**:
  - `AppPermission`、`SystemAppPermissionProvider`、`PermissionGuideModel`、`SystemSettingsOpener`（`Privacy_AudioCapture` と `Privacy_ScreenCapture` のディープリンク整理・フォールバック付き）を更新する。
  - `L10n+Settings` / `Localizable.strings`（日英）から「マイクにも ScreenCaptureKit を使うため画面収録権限が必要」の旧説明を削除し、システム音声とスクリーンショットの権限の違いを案内する。
  - 既存ユーザー向けの移行案内・エラーメッセージは、段階 0-B の旧版→新版アップグレード試験の実測結果（新規許可が必要になる条件）に合わせて確定する。

### 段階 4：ドキュメント・同梱スキル更新

`AGENTS.md` の Definition of Done に従い、同じ変更で以下を更新する：

- `docs/architecture/audio-transcription-data-flow.md`（物理キャプチャ層・所有境界の更新）
- `ARCHITECTURE.md`:
  - `Conformance Status` の `System-audio runtime isolation`（`concrete SCStream` の記述を Core Audio Process Tap へ更新）
  - `Remediation Plan` の `R6`（`ScreenCaptureKit` / `SCStream` の記述を更新）
  - `Runtime Data Flow`（キャプチャ層の型名が変わる場合）
- `README.md` / `README_ja.md`（PR #158 で追記した「マイクのみの録音でも画面収録権限が必要」記述を更新）
- `apps/macos/Sources/DahliaFoundation/Skills/dahlia-guide/references/`（権限・録音・スクショ説明）
- `SettingsCatalog.swift` および `dahlia-guide/references/settings.md`（設定・権限表示に影響がある場合）

## 対象外とするサーフェス

- **Server / Private Web / Electron alpha（`apps/server`, `packages/ui`, `apps/desktop`）**: macOS ネイティブ録音経路の変更であり影響なし。
- **Desktop v2（`apps/desktop-v2`）**: 既に Electron の `audio: "loopback"`（Core Audio Tap）前提で設計済みのため対象外。
- **Local MCP（`dahlia-mcp`）**: 音声キャプチャの内部バックエンド変更であり、MCP ツール・イベント契約は変わらない。
- **Zoom 保護画面のスクリーンショット取得迂回**: Zoom のセキュリティ保護機能の意図に反するため、保護対象ミーティングでのスクショ撮影迂回は行わない。

## 完了条件

### 自動検証
- `swift build` が通る。
- `swift test --filter DahliaCaptureTests`、`swift test --filter DahliaRecordingWorkflowTests`、`swift test --filter DahliaUITests`（および必要に応じて `swift test --experimental-maximum-parallelization-width 4`）が通り、**テスト集計行で対象テストが実際に実行されたこと** を確認する。
- `CI=true ./scripts/lint.sh` が通る。
- 以下の境界をカバーするユニットテストを追加／更新する：
  - 録音開始・停止・デバイス切替
  - 音源再構成（録音中の片方 OFF・マイク差し替え・AEC バイパスで他方音源の録音保存が途切れず継続すること。特に候補 A 採用時は必須）
  - 権限拒否マトリクス（AEC OFF マイク単独がマイク権限のみで開始できること、AEC ON マイクが `AudioCapture` 不可時に raw＋警告へ縮退すること、システム音声録音時の拒否挙動）

### 実機検証（`./scripts/run-dev.sh` の署名済みアプリで実施）
1. **Zoom（Prevent screen capture ON）× パターン A（Zoom 先行）× スクショ未設定**: Zoom 画面がグレー化せず、システム音声・マイクともに正常に録音・文字起こしできる。
2. **Zoom（Prevent screen capture ON）× パターン B（Dahlia 先行）× スクショ未設定**: 同上でグレー化せず、停止後も異常が残らない。
3. **Microsoft Teams 通話との共存**: 内蔵マイク（AEC ON）・外部 USB マイク（raw / AEC ON）・Bluetooth（AirPods 等）のすべてで、Dahlia 録音開始・停止によって Teams のマイク入力が停止・劣化しない。
4. **録音中のデバイス切替・音源再構成**: 出力デバイス切替（内蔵スピーカー ↔ AirPods ↔ 外部モニター）、マイク切替・抜去、録音中の片方音源 OFF／再 ON で録音が無音固着・他方中断・クラッシュしない。出力変更時はシステム音声の停止通知と再有効化後の新範囲を確認する。
5. **AEC3 品質**: 内蔵スピーカー＋内蔵マイクで `MicrophoneRecognitionTestView` の ERLE・遅延・文字起こし結果が現行と同等以上である。
6. **権限分離（新規許可状態）**: 検証用 macOS ユーザーまたは専用 bundle ID で製品版（`com.dahlia.app`）と隔離したうえ、`tccutil reset AudioCapture <検証用bundle-id>` で対象アプリだけをリセットし、対象アプリの画面収録権限 OFF の状態で、音声のみの録音が「システムオーディオ録音のみ」＋「マイク」権限だけで完結し画面収録権限を要求されないこと、および権限拒否マトリクス（AEC OFF マイク単独／AEC ON マイク raw 縮退／システム音声）が期待どおり動くことを確認する（bundle ID を省いた `tccutil reset AudioCapture` は全アプリの権限を消すため実行しない）。
7. **既存ユーザーのアップグレード移行（権限リセットなし）**: 同じ署名 identity・bundle ID を保った旧版 → 新版で、画面収録「許可済み」「未許可」「拒否済み」の各状態から権限リセットなしに起動し、録音・マイク診断・権限設定画面の遷移と案内が破綻しないことを確認する。

## 未解決事項・判断待ち

- **段階 0（事前実験＋PoC）の未実施**: Zoom 保護機能が Core Audio Process Tap（`AudioCapture` TCC）や `SCShareableContent` に反応しないか、パターン B の真因と復旧手段、および新マイク経路（候補 A/B/C）と Teams／Bluetooth の共存性は実機検証でのみ確定できる。
- **保護有効な Zoom 会議でスクリーンショットを使う場合の体験（ユーザー判断待ち）**: 本対応後も、ユーザーがスクリーンショット対象に Zoom（またはデスクトップ全体）を選んだ場合や、「会議リンクから自動でウィンドウを選ぶ（`automaticScreenshotSelectsMeetingWindow`、既定 OFF）」が ON の場合は `SCStream` が起動して Zoom がグレー化する。迂回はしない前提の上で、設定画面や録音パネルに注意案内を出すか、あるいは現状どおり利用者が「未設定」へ切り替える運用にするかを決める必要がある。
- **Bluetooth デバイス（AirPods 等）のサンプルレート／プロファイル切替**: マイク入力開始に伴う HFP 遷移と Tap 側の出力フォーマット変化が重なるため、段階 0-B・段階 1 で入念に検証する。
- **既存ユーザーのアップグレード時 TCC 移行挙動（未確認）**: 現行版で「画面収録」を許可済みのユーザーが新版へ移行した際、macOS の「システムオーディオ録音のみ」許可ダイアログが新たに 1 回表示されるか、あるいは既存許可が引き継がれるかは未確認。段階 0-B の権限リセットなしアップグレード試験で実測し、その結果に応じて設定 UI とリリースノートの案内を確定する。
