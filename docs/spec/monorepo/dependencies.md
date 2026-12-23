# Bun と共通 UI の依存管理

Bun 1.4.5 と Node.js 24 を使う。リポジトリのルートで `bun run setup` を実行すると、共通 UI、Pi の各パッケージ、Electrobun 版の依存関係がそれぞれの `bun.lock` からインストールされる。依存関係を変更するときは対象ディレクトリで `bun install` を実行し、同じ場所のロックファイルをコミットする。

- `bun run check` は共通 UI の生成物・lint・型・テスト、Pi の生成物とテスト、Electrobun 版の型・テストを順に検査する。Pi のテストは実行環境に合わせて Node.js で動かす。
- `bun run build` は macOS 同梱の Documents、チャット、Canvas、Pi 拡張を再生成する。生成物とライセンスを一緒にコミットする。
- [Electrobun 版](../../../apps/desktop/README.md) の通常ビルドには `apps/desktop-native`、更新を有効にした配布ビルドにはさらに `apps/desktop-updates` を使う。どちらも `apps/macos` やその Swift パッケージに依存しない。
- `packages/desktop-native` は両アプリが各ターゲットから参照する Swift ソースを持つ。`packages/ui/Resources` は共通 UI が生成する WebView 資産、両アプリで使う Agent の画像と各ライセンスを持つ。共通 UI はホスト側の DB やネイティブ API に依存しない。
- `packages/pi-shared` は共通のモデル定義・接続処理と単独で動く `pi-hermes-skills` を持つ。Electrobun 版にはスキルの検査処理と定義だけを取り込み、スキルの自動最適化は含めない。

## 自動チェックアウト

Pullfrog の [Post-checkout script](https://pullfrog.com/docs/hooks) は、レビュー対象のブランチへ切り替えた後に次の処理を実行する。共通 UI の Bun ロックファイルがない移行前のブランチでは、ルートの `setup` を呼び出さない。

```sh
if [ -f packages/ui/bun.lock ]; then
  npm exec --yes --package=bun@1.4.5 -- bun run setup
fi
```
