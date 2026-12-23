import { expect, test } from "bun:test";
import { fileChanges, visibleLines } from "../src/ui/chat/file-changes";

test("separated edits keep independent line numbers across a long unchanged section", () => {
  const middle = "今週の進捗\n".repeat(4000);
  expect(fileChanges(`Title\nold\n${middle}last`, `Title\nnew\nextra\n${middle}end`)).toEqual([
    {oldLine: 2, newLine: 2, removed: ["old\n"], added: ["new\n", "extra\n"]},
    {oldLine: 4003, newLine: 4004, removed: ["last"], added: ["end"]},
  ]);
});

test("blank lines, trailing spaces, line endings and an empty document remain distinct", () => {
  expect(fileChanges("", "")).toEqual([]);
  expect(fileChanges("", "\n")).toEqual([{oldLine: 1, newLine: 1, removed: [], added: ["\n"]}]);
  expect(fileChanges("a\nb\nc\n", "a\nc\n")).toEqual([{oldLine: 2, newLine: 2, removed: ["b\n"], added: []}]);
  expect(fileChanges("a\n", "a")).toEqual([{oldLine: 1, newLine: 1, removed: ["a\n"], added: ["a"]}]);
  expect(fileChanges("a\rb\r\nc", "a\rb\nc")).toEqual([{oldLine: 2, newLine: 2, removed: ["b\r\n"], added: ["b\n"]}]);
  expect(visibleLines(["\n", "a \t\n", "\r\n", "b\r", "end"])).toBe("↵\na·⇥\n␍↵\nb␍\nend");
});

test("changes are bounded and lossless for repeated lines, large edits and the largest blank document", () => {
  const examples = [
    ["\n".repeat(65536), ""],
    ["a\nkeep\n".repeat(5000), "b\nkeep\n".repeat(5000)],
    ["left\n".repeat(200) + "same\nold", "right\n".repeat(200) + "same\nnew"],
    ["start\nold\nbase\nend\n", "start\nbase\nnew\nend\n"],
    ["a\na\nb\na\nc\na\n", "x\na\na\nb\nc\n"],
    [" ".repeat(65535) + "x", " ".repeat(65535) + "y"],
  ];
  for (const [before, after] of examples) {
    const changes = fileChanges(before, after);
    expect(changes.length).toBeLessThanOrEqual(32);
    const original = before.match(/[^\n]*\n|[^\n]+$/g) ?? [];
    let cursor = 0;
    const output: string[] = [];
    for (const change of changes) {
      output.push(...original.slice(cursor, change.oldLine - 1));
      expect(change.newLine).toBe(output.length + 1);
      expect(change.removed.length + change.added.length).toBeGreaterThan(0);
      cursor = change.oldLine - 1 + change.removed.length;
      expect(original.slice(change.oldLine - 1, cursor)).toEqual(change.removed);
      output.push(...change.added);
      expect(visibleLines(change.removed).length > 0).toBe(change.removed.length > 0);
    }
    expect(output.concat(original.slice(cursor)).join("")).toBe(after);
  }
});
