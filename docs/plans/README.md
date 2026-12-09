# Plans

ここは進行中の実装計画の入口であり、現行仕様の正本ではない。現在の契約は [Spec index](../spec/README.md) を参照する。

## 進行中の計画

| 計画 | 状態 |
| --- | --- |
| [Pi の自己学習（メモリー・スキル改善・定期実行）](2026-11-15-pi-self-learning.md) | 実装・自動検証済み。現在の契約は[自己学習](../spec/desktop/pi-self-learning.md)。定期実行はエージェントのタイマーに置き換えた。実モデルの30会話評価・費用計測と実アプリの手動操作確認が残る |
| [Desktop v2（Electron、独立実装）](2026-11-20-desktop-v2.md) | 推奨案で実装・自動検証済み。実 Workspace での要約と実機でのシステム音声録音は未確認。Tenet の例外はユーザー確認待ち |
| [ドキュメント管理方針の見直し](2026-11-20-documentation-management.md) | 試行と一括移行を実施。ユーザーのレビュー待ち |
| [macOS アプリの応答性：構成の作り直し](2026-11-20-macos-responsiveness-rearchitecture.md) | P0・P1（`DatabasePool` 化）・P3（サイドバー/サムネイル/ライブ字幕）・P4（文字起こし WebSurface）・P5（`task-detached` lint）を実装・自動検証済み。ライブ字幕とライブ文字起こしの実機計測（録音が必要）が残る。当時見送った P2（`CaptionViewModel` 分割）と `createEmptyMeeting`/`materializeDraftMeeting` 非同期化は[デスクトップアプリ再構築計画](2026-12-08-desktop-architecture-review-plan.md)で採択（2026-12-08 承認） |
| [単一アカウントへの移行とプロバイダーアカウント](2026-11-23-single-account-provider-accounts.md) | 段階 1〜4 を実装済み。実アプリでの確認、残りの片付け（計画の「段階 4 の進捗」）、旧ディレクトリと旧設定キーの削除（1 リリース後）が残る |
| [Always-on エージェント](2026-11-19-always-on-agent.md) | 段階0〜2を実装・自動検証済み。[仕様](../spec/desktop/always-on-agent.md)はユーザー承認済み。実アプリでの設定画面の確認が残る。段階3以降は Dahlia Bot の計画に移した |
| [Dahlia Bot（AI 秘書）](2026-11-23-dahlia-bot-secretary.md) | 3A-0、3A-2、3A-5 を実装・自動検証済み。Router・秘書のスレッド・Worker は、1本のスレッドにまとめる改修で Super Agent とそのタスクのスレッドに置き換えた。3A-1、3A-3、3A-4、3B は未着手 |
| [Super Agent（旧称 Dahlia Bot）を1本のスレッドにまとめる改修](2026-11-25-dahlia-bot-thread.md) | 実装・自動検証済み。タスクは Super Agent が起動したスレッドに付ける記録。実アプリと実モデルでの確認が残る |
| [エージェントを複数持てるようにする](2026-11-26-multi-agent.md) | 段階1〜6を実装・自動検証済み。[仕様](../spec/desktop/always-on-agent.md)に反映。実アプリでの画面の確認が残る |
| [デスクトップアプリのバックアップの刷新](2026-11-27-desktop-backup-redesign.md) | 段階1〜3を実装・自動検証済み。[仕様](../spec/desktop/database-backup.md#保存先)に反映。実際の Google アカウントと Databricks workspace での確認が残る |
| [デスクトップアプリのトレーシング](2026-11-27-desktop-tracing.md) | 段階 0〜3 を実装・自動検証済み。[仕様](../spec/desktop/tracing.md)に反映。実アプリでの確認と、共有テーブルを後から使う利用者の権限の確認が残る |
| [dahlia-mcp の確定文字起こし配信（MCP Events）](2026-11-28-mcp-live-transcript-events.md) | 実装・自動検証済み（表を使わない形に見直し）。現在の契約は[ライブイベント](../spec/desktop/local-mcp-and-projects.md#ライブイベント)。実アプリでの録音による確認が残る |
| [データベーススキーマ：データ増加への備え](2026-11-29-database-schema-scaling.md) | 実装・自動検証済み。現在の契約は[自己学習](../spec/desktop/pi-self-learning.md#ふり返りの実行)。実アプリでの確認と、実際のモデルエラーでの確認が残る |
| [デスクトップアプリの設定ページの構成見直し](2026-11-29-desktop-settings-structure.md) | 段階 1（サイドバーの再編）と段階 2（表示名の変更）を実装・自動検証済み。実アプリでの画面と用事の確認が残る。段階 3・4 はユーザーの判断待ち |
| [ミーティング Canvas](2026-11-29-meeting-canvas.md) | 段階 1〜3 を実装・自動検証済み。現在の契約は[ミーティング Canvas](../spec/desktop/meeting-canvas.md)。実アプリでの確認が残る |
| [メモリーの再設計：エージェントごとの記憶](2026-11-30-agent-memory.md) | 実装・自動検証済み。現在の契約は[自己学習](../spec/desktop/pi-self-learning.md#エージェントのメモリー)。実モデルでの使い分けと実アプリの画面の確認が残る |
| [定期実行をエージェントのタイマーに統合する](2026-11-30-agent-timers.md) | 段階1・2を実装・自動検証済み。現在の契約は[always-on エージェント](../spec/desktop/always-on-agent.md)。実アプリでの確認が残る。段階3は未定 |
| [ライブキャンバス：録音中の確定文を会議のチャットへ届け、Canvas へリアルタイムに描く](2026-11-30-live-meeting-auto-follow.md) | 段階 1〜4 を実装・自動検証済み。現在の契約は[録音中のキャンバスの更新](../spec/desktop/meeting-canvas.md#録音中のキャンバスの更新)。実録音での確認が残る |
| [エージェントによる設定の確認と変更](2026-11-30-agent-settings-access.md) | 段階 1・2 を実装・自動検証済み。現在の契約は[設定の確認と変更](../spec/desktop/settings.md)。実アプリと実モデルでの確認が残る |
| [スライド：Canvas とは別の、ページで区切った成果物（artifacts）](2026-12-02-artifacts-slides.md) | 段階 1（保存、MCP、検証、承認、バックアップ）と段階 2（独立ウィンドウ、Workspace のページ、アーティファクトのページ、会議のタブ、削除）を実装・自動検証済み。現在の契約は[スライド](../spec/desktop/slides.md)。実アプリでの表示の確認と、段階 3・4（画像の取り込み、書き出し）が残る |
| [デスクトップアプリ（macOS）アーキテクチャ ゼロベースレビューと再構築計画](2026-12-08-desktop-architecture-review-plan.md) | Phase 0〜6 の主要構造を実装・自動検証済み（2026-12-09）。UI・録音・AI・設定・認証・カレンダー・永続化をターゲット分離し、app/UI/RecordingWorkflow/MCP の GRDB・Storage 直接依存を撤去。型付き設定・通知、機能 Store、AI actor 分割、各層のテストターゲットと依存検査を実装した。lint 最終目標値への収束と、署名済みアプリの録音・Speech・OAuth・復元・全画面の実機確認が残る。最新の検証結果と完了判定は計画書を参照 |
| [デスクトップアプリ（macOS）アーキテクチャ ゼロベースレビューと再設計プラン（第2世代）](2026-12-09-desktop-architecture-zero-base-redesign.md) | Phase 0〜5 の構造変更、Phase 6 の層別テスト移設・ガバナンス・自動検証・署名パッケージ検証を完了（2026-12-09）。実機操作・録音／要約／Always-on の負荷計測はユーザー指示により対象外。計測根拠のない起動後ろ倒し・JSC 共有・actor 分割は採用しない。検証件数・ビルド比較・未検証の境界は計画書の Phase 6 を参照 |
| [Zoom スクリーンキャプチャ防止機能との共存：音声キャプチャの非 ScreenCaptureKit 化](2026-12-10-zoom-screen-capture-protection-audio-capture.md) | 段階 1〜4（Core Audio Process Tap＋入力専用 AUHAL＋権限分離＋CGWindowList 移行）を実装・自動検証済み（2026-12-10）。Zoom Prevent screen capture・Microsoft Teams・Bluetooth・AEC3・権限移行の実機確認が残る |

## 計画の扱い

新しい計画は対象、状態、完了条件、未解決事項を明記する。完了したら、現在の契約・未解決事項・未検証の事項を `docs/spec/` の該当する仕様へ移し、計画は削除する。削除した計画とレビュー記録の原文は git の履歴で辿れる。
