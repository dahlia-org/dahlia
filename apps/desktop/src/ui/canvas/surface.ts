import type { Client } from "../../contract/api";
import { canvasData } from "../../contract/canvas";
import { requestError, translate } from "../language-core";

export type Surface = Window & {dahliaCanvas?: {apply(input:{source:string;reset:boolean}):Promise<void>}};

export function connectCanvas(surface:Surface, api:Pick<Client,"openViewLink">, error:(message:string)=>void) {
  const doc = surface.document;
  let closed = false;
  let applied = false;
  let version = 0;
  let pending = Promise.resolve();
  function open(event:MouseEvent) {
    const link = (event.target as Element|null)?.closest?.("a");
    if (!link) return;
    event.preventDefault();
    event.stopPropagation();
    const href = link.getAttribute("href") ?? link.getAttributeNS("http://www.w3.org/1999/xlink","href");
    if (href && /^https?:\/\//i.test(href)) {
      void api.openViewLink({href}).catch(reason => { if (!closed) error(requestError(reason)); });
    }
  }
  doc.addEventListener("click",open,true);
  return {
    update(source:string) {
      const request = ++version;
      error("");
      pending = pending.then(async () => {
        if (closed || request!==version) return;
        canvasData(source);
        await surface.dahliaCanvas!.apply({source,reset:!applied});
        applied = !!doc.querySelector(".kumu-canvas-heading");
        if (!applied) throw new Error("Missing Canvas heading");
      }).catch(() => {
        applied = false;
        if (!closed && request===version) error(translate("Canvas を読み込めません。"));
      });
      return pending;
    },
    close() {
      closed = true;
      doc.removeEventListener("click",open,true);
    },
  };
}
