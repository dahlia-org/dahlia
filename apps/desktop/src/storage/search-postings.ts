import type { SearchToken } from "../contract/search-dictionary";

export const digestText = (text: string) => new Bun.CryptoHasher("sha256").update(text).digest("hex");
export const partitions = Array.from({length: 32}, (_, index) => index.toString(16).padStart(2, "0"));
export const postingBytes = 3 * Uint32Array.BYTES_PER_ELEMENT;
export const encodeWord = (word: string) => Buffer.from(word).toString("hex");

export function partitionFor(target: string) {
  return partitions[Number(Bun.SHA256.hash(target)[0]) % partitions.length]!;
}

export function readPosting(bytes: Uint8Array) {
  if (bytes.byteLength !== postingBytes) return;
  const span = new DataView(bytes.buffer, bytes.byteOffset, postingBytes);
  return {start: span.getUint32(0, true), end: span.getUint32(4, true), count: span.getUint32(8, true)};
}

export class FieldPostings {
  private words = new Map<string, number>();
  private offsets: number[] = [];
  private base = 0;

  add(chunk: string, tokens: SearchToken[]) {
    const length = Buffer.byteLength(chunk);
    for (const {word, start, end} of tokens) {
      if (!word || start < 0 || end <= start || end > length) continue;
      const existing = this.words.get(word);
      if (existing !== undefined) this.offsets[existing + 2]!++;
      else {
        this.words.set(word, this.offsets.length);
        this.offsets.push(this.base + start, this.base + end, 1);
      }
    }
    this.base += length;
  }

  encode(partition: string) {
    const terms = Array.from(this.words.keys(), word => partition + encodeWord(word));
    return {words: terms.join(" "), positions: new Uint8Array(Uint32Array.from(this.offsets).buffer)};
  }
}
