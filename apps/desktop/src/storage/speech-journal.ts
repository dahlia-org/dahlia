import { closeSync, constants, fstatSync, openSync, readSync } from "node:fs";
import { join } from "node:path";
import { validLine, type Utterance } from "../contract/media";

export class SpeechJournal {
  readonly path: string;
  private position = 0;
  private sequence = 0;
  private sealed = false;
  private buffer = Buffer.allocUnsafe(256 * 1024);
  private decoder = new TextDecoder("utf-8", {fatal:true});

  constructor(directory: string) {
    this.path = join(directory, "speech.ndjson");
  }

  read(accept: (line: Utterance, sequence: number) => void, drain = false) {
    const file = openSync(this.path, constants.O_RDONLY | constants.O_NOFOLLOW);
    try {
      const stat = fstatSync(file);
      if (!stat.isFile() || stat.size < this.position) return false;
      while (this.position < stat.size) {
        const length = readSync(file, this.buffer, 0, this.buffer.length, this.position);
        const chunk = this.buffer.subarray(0, length);
        let start = 0;
        for (let end = chunk.indexOf(10); end >= 0; end = chunk.indexOf(10, start)) {
          if (this.sealed) return false;
          let entry;
          try { entry = JSON.parse(this.decoder.decode(chunk.subarray(start, end))); } catch { return false; }
          if (entry?.count === this.sequence && !entry.line) this.sealed = true;
          else {
            if (entry?.sequence !== this.sequence + 1 || !validLine(entry.line)) return false;
            accept(entry.line, entry.sequence);
            this.sequence++;
          }
          this.position += end - start + 1;
          start = end + 1;
        }
        if (!start) return !drain && length < this.buffer.length;
        if (!drain) break;
      }
      return !drain || this.sealed;
    } finally { closeSync(file); }
  }
}
