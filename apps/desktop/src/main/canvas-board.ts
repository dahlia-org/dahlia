import { canvasData } from "../contract/canvas";
import type { DocumentEdit, DocumentPage } from "../contract/library";
import { compileBoard } from "../platform/canvas-compiler";
import type { Store } from "../storage/store";

type CanvasStore = Pick<Store,"library"|"documents">;

export function requireCanvas(store: CanvasStore,id:string,base:string|null) {
  if (store.library.metadata(id).trashed || store.documents.current({id,kind:"canvas"})!==base) {
    throw new Error("会議または Canvas が変更されました。もう一度実行してください。");
  }
}

export async function validateBoard(page:DocumentPage) {
  if (!page.current) return;
  let data:ReturnType<typeof canvasData>;
  try { data=canvasData(page.body); }
  catch { throw new Error("保存済みのキャンバスを読み込めません。"); }
  await compileBoard(data.input);
}

export async function saveCanvas(store: CanvasStore,edit:DocumentEdit,origin:string,check?:()=>void) {
  const {id,base,body}=edit;
  const key={id,kind:"canvas"} as const;
  if (edit.kind!=="canvas") throw new Error("文書の種類が不正です。");
  requireCanvas(store,id,base);
  const {input}=canvasData(body);
  if (base && !edit.restoreFrom) await validateBoard(store.documents.read(key));
  await compileBoard(input);
  check?.();
  requireCanvas(store,id,base);
  return store.documents.save(edit,origin);
}
