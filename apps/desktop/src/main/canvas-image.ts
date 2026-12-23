import { canvasData, type CanvasImage, type CanvasRender } from "../contract/canvas";
import type { Store } from "../storage/store";

export function canvasImages(store:Pick<Store,"documents"|"library">,render:(input:CanvasRender)=>Promise<CanvasImage>) {
  let rendering=false;
  return async (id:string,format:CanvasRender["format"],crop?:string,revision?:string)=>{
    if (rendering) throw new Error("別の Canvas を描画中です。");
    const key={id,kind:"canvas"} as const;
    const {current,body}=store.documents.read(key);
    if (!current || (revision!==undefined && revision!==current) || store.library.metadata(id).trashed) throw new Error("現在の版を選択してください。");
    const {node_ids,group_ids}=canvasData(body);
    if (crop!==undefined && !node_ids.includes(crop) && !group_ids.includes(crop)) throw new Error("対象が見つかりません。");
    rendering=true;
    try {
      const image=await render({source:body,crop,format});
      if (store.documents.current(key)!==current || store.library.metadata(id).trashed) throw new Error("Canvas が変更されました。");
      if (!["image/"+format,...(format==="webp" ? ["image/jpeg"] : [])].includes(image.mimeType) || !image.data || image.data.length>8_000_000) {
        throw new Error("画像を読み込めません。");
      }
      return image;
    } finally { rendering=false; }
  };
}
