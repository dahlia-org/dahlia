import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Store } from "../../src/storage/store";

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
