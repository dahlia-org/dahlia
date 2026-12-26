import { expect, test } from "bun:test";
import { appendFileSync, writeFileSync } from "node:fs";
import { followOutput } from "../dev/output";
import { temporaryDirectories } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

test("a fast exit forwards the entire startup error before the first change event", () => {
  const path = temporaryDirectory() + "/stderr";
  const chunks: Buffer[] = [];
  const message = "退避してください。Run bun run dev --reset-db\n" + "stack frame\n".repeat(15);
  writeFileSync(path, "previous launch\n");
  {
    using log = followOutput(path, chunk => chunks.push(chunk));
    appendFileSync(path, message);
  }
  expect(Buffer.concat(chunks).toString()).toBe(message);
});

test("exit forwards only the unread bytes after live output", async () => {
  const path = temporaryDirectory() + "/stdout";
  const chunks: Buffer[] = [];
  const live = Promise.withResolvers<void>();
  const message = Buffer.from("録音".repeat(16000));
  {
    using log = followOutput(path, chunk => {
      chunks.push(chunk);
      live.resolve();
    });
    appendFileSync(path, message.subarray(0, 2));
    await live.promise;
    appendFileSync(path, message.subarray(2));
  }
  expect(Buffer.concat(chunks).equals(message)).toBe(true);
});
