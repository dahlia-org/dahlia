# Bun と共通 UI の依存管理

Bun 1.4.5 と Node.js 24 を使う。リポジトリのルートで `bun run setup` を実行すると、共通 UI、Pi の各パッケージ、Electrobun 版の依存関係がそれぞれの `bun.lock` からインストールされる。依存関係を変更するときは対象ディレクトリで `bun install` を実行し、同じ場所のロックファイルをコミットする。

- `bun run check` は共通 UI の生成物・lint・型・テスト、Pi の生成物とテスト、Electrobun 版の型・テストを順に検査する。Pi のテストは実行環境に合わせて Node.js で動かす。
- `bun run build` は macOS 同梱の Documents、チャット、Canvas、Pi 拡張を再生成する。生成物とライセンスを一緒にコミットする。
- [Electrobun 版](../../../apps/desktop/README.md) は単独でも開発できる。共通 UI はホスト側の DB やネイティブ API に依存しない。

## 自動チェックアウト

Pullfrog の [Post-checkout script](https://pullfrog.com/docs/hooks) は、レビュー対象のブランチへ切り替えた後に次の処理を実行する。共通 UI の Bun ロックファイルがない移行前のブランチでは、ルートの `setup` を呼び出さない。

```sh
if [ -f packages/ui/bun.lock ]; then
  npm exec --yes --package=bun@1.4.5 -- bun run setup
fi
```
