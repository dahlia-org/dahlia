# Plans

ここは進行中の実装計画の入口であり、現行仕様の正本ではない。現在の契約は [Spec index](../spec/README.md)、macOS の内部設計は [Desktop architecture](../architecture/desktop-architecture.md) を参照する。

## 進行中の計画

| 計画 | 状態 |
| --- | --- |
| [Zoom の画面保護と音声キャプチャ](2026-12-10-zoom-screen-capture-protection-audio-capture.md) | 段階 1〜4 を候補 B（AUHAL＋CoreAudio Process Tap）で実装・自動検証済み。Zoom・Teams・Bluetooth・AEC3 品質・権限移行の実機検証が残る |
| [Dahlia Bot（AI 秘書）](2026-11-23-dahlia-bot-secretary.md) | 3A-0、3A-2、3A-5 を実装・自動検証済み。Router・秘書のスレッド・Worker は 1 本のスレッド（Agent とそのタスクのスレッド）に統合済み。3A-1、3A-3、3A-4、3B 以降は未着手 |
| [デスクトップアプリの設定ページの構成見直し](2026-11-29-desktop-settings-structure.md) | 段階 1（サイドバーの再編）と段階 2（表示名の変更）を実装・自動検証済み。段階 3・4 はユーザーの判断待ち |
| [スライド：Canvas とは別の、ページで区切った成果物（artifacts）](2026-12-02-artifacts-slides.md) | 段階 1・2 を実装・自動検証済み。現在の契約は [スライド](../spec/desktop/slides.md)。段階 3・4（画像の取り込み、書き出し）が残る |

## 計画の扱い

新しい計画は対象、状態、完了条件、未解決事項を明記する。完了したら、現在の契約・未解決事項・未検証の事項を `docs/spec/` または `docs/architecture/` へ移し、計画は削除する。削除した計画とレビュー記録の原文は git の履歴で辿れる。
