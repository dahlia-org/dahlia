# Upstream

Source: https://github.com/mats16/pi-session-slim/tree/9ae7c1704967687e5658b9e6ccfba26af908823f (MIT; see `LICENSE`).

`webp.mjs`, `index.test.ts` and `LICENSE` are unchanged copies; update them together from one commit.
`index.ts` changes restoration equality for session headers: headers differing only in `cwd` are the same record.
Dahlia updates an archived stub's `cwd` before Pi validates the path, then sets the restored header's `cwd` before Pi opens it.
Restoration checks the stub identity, size and modification time after asynchronous reads and refuses to overwrite concurrent changes; a retry merges appended records.
Archive image conversion is limited to tool results; user attachments remain unchanged. `README.md` reflects this limit.
The extension accepts a startup-readiness callback and deferred reload for RPC hosts. A failed, cancelled or timed-out
startup restore blocks input and reports failure to Dahlia before chat starts. Dahlia requires a successful reload acknowledgement for every existing session, avoiding filesystem snapshot races. RPC resume hooks reschedule automatic archiving after reload; runtimes without zstd still acknowledge plain-session reloads while compression stays disabled. Successful deferred reload reports
readiness through the new session context, because the previous context becomes stale during a session switch.
`package.json` pins the upstream dependency ranges to the versions of upstream's `package-lock.json` and adds the build.
`scripts/build.mjs` bundles both modules for the macOS app's `PiExtension/pi-session-slim`. In the bundled worker it
replaces `import.meta.resolve(entry)` with `import.meta.url` and copies the three codec `.wasm` files beside it, because
no `node_modules` ships with the app.
