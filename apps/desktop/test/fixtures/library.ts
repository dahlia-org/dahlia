import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Store } from "../../src/storage/store";

const headers = {
  webp: [..."RIFF"].map(char => char.charCodeAt(0)).concat(0, 0, 0, 0, ...[..."WEBPVP8 "].map(char => char.charCodeAt(0))),
  jpeg: [0xff, 0xd8, 0xff, 0xe0],
  png: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
};

export function testImage(format: keyof typeof headers = "jpeg", ...body: number[]) {
  return Uint8Array.of(...headers[format], ...body);
}

export class LibraryFixture {
  readonly root = mkdtempSync(join(tmpdir(), "dahlia-library-"));
  readonly id = crypto.randomUUID();
  readonly other = crypto.randomUUID();
  store = new Store(this.root);

  constructor() {
    this.store.materialize({id: this.id, title: "朝会", created: 1000, note: "予算"});
    this.store.materialize({id: this.other, title: "夕会", created: 2000, note: ""});
  }

  reopen(connectionId?:string) {
    this.store.close();
    this.store = new Store(this.root,connectionId);
    return this.store;
  }

  [Symbol.dispose]() {
    this.store.close();
    rmSync(this.root, {recursive: true, force: true});
  }
}
