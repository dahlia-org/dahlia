# Upstream source

Source: https://github.com/mats16/pi-auto-review/tree/a6f73b690a08920a5307b088989cd87678de21c8 (MIT; see LICENSE).

`index.ts`, `LICENSE` and `package.json` are unchanged copies. Dahlia imports only `review()` and `configured` from
`index.ts` in the Electrobun adapter. Pi never loads the package's extension. Update all three files together from one reviewed commit and record it above.
