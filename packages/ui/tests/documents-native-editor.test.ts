import { afterEach, expect, it, vi } from "vitest";
import { DocumentCore, type DocumentBlock } from "../src/documents/core";
import { DocumentEditorHydration } from "../src/documents/editor";
import { firstText, deleteFirst } from "./fixtures/document-helpers";
import type * as Y from "yjs";

afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals(); vi.doUnmock("../src/documents/editor"); });

it("hands every edit and recovery to native immediately without a timer or duplicate drain", async () => {
  vi.useFakeTimers();
  let recover!: (blocks: DocumentBlock[]) => void;
  let document!: Y.Doc;
  const postMessage = vi.fn();
  vi.doMock("../src/documents/editor", () => ({ DocumentEditorHydration,
    mountDocumentEditor: (_element: unknown, doc: Y.Doc, _editable: boolean, _placeholder: string, _error: unknown, onRecovery: typeof recover) => {
      recover = onRecovery; document = doc;
      return { isEditable: true, on: (event: string, callback: () => void) => { if (event === "create") callback(); } };
    },
  }));
  vi.stubGlobal("window", { webkit: { messageHandlers: { document: { postMessage } } }, document: { getElementById() { return {}; }, addEventListener() {} } });
  await import("../src/documents/native-editor");
  const seed = new DocumentCore(); seed.insertText("seed", () => "first");
  window.dahliaDocument.open(seed.checkpoint(), true, "");
  const blocks = [{ id: "purged", type: "paragraph", text: "日確定本語" }];
  try {
    const updates = () => postMessage.mock.calls.map(([value]) => value as { type: string; update: string; recovery?: string })
      .filter((value) => value.type === "update");
    firstText(document).insert(4, " one");
    expect(updates()).toHaveLength(1);
    seed.apply(updates()[0]!.update);
    expect(seed.projection().text).toBe("seed one");
    recover(blocks);
    expect(updates()).toHaveLength(2);
    expect(JSON.parse(updates()[1]!.recovery!)).toEqual(blocks);
    expect(window.dahliaDocument.drain()).toBeNull();
    await vi.advanceTimersByTimeAsync(50);
    expect(updates()).toHaveLength(2);
    firstText(document).insert(8, " two");
    expect(updates()).toHaveLength(3);
    seed.apply(updates()[2]!.update);
    expect(seed.projection().text).toBe("seed one two");
    // Native may still be saving an earlier update when a remote purge arrives.
    firstText(document).insert(12, " 保存前");
    expect(updates()).toHaveLength(4);
    deleteFirst(seed); seed.purgeDeletedBlocks(Date.now() + 1);
    window.dahliaDocument.receive(seed.checkpoint());
    const late = updates().at(-1)!;
    expect(JSON.parse(late.recovery!)).toEqual([{ id: "first", type: "paragraph", text: "seed one two 保存前" }]);
    seed.apply(late.update);
    expect(seed.projection().text).toBe("");
    expect(window.dahliaDocument.drain()).toBeNull();
  } finally { document.destroy(); seed.destroy(); }
});
