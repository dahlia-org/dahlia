# Upstream

Source: https://github.com/mats16/pi-session-slim/tree/9ae7c1704967687e5658b9e6ccfba26af908823f (MIT; see `LICENSE`).

`webp.mjs`, `index.test.ts`, `README.md` and `LICENSE` are unchanged copies; update them together from one commit.
`index.ts` changes restoration equality for session headers: headers differing only in `cwd` are the same record.
Dahlia updates an archived stub's `cwd` before Pi validates the path, then sets the restored header's `cwd` before Pi opens it.
`package.json` pins the upstream dependency ranges to the versions of upstream's `package-lock.json` and adds the build.
`scripts/build.mjs` bundles both modules for the macOS app's `PiExtension/pi-session-slim`. In the bundled worker it
replaces `import.meta.resolve(entry)` with `import.meta.url` and copies the three codec `.wasm` files beside it, because
no `node_modules` ships with the app.
