import { svgImage } from "../ui/svg-image";
import type { CanvasImage, CanvasRender } from "../contract/canvas";

type Surface = Window & {dahliaCanvas?:{snapshot(source:string,crop:string|null):Promise<[number,number]>}};

async function draw(frame:HTMLIFrameElement,{source,crop,format}:CanvasRender):Promise<CanvasImage> {
  await new Promise<void>((resolve,reject)=>{
    frame.onload=()=>resolve();
    frame.onerror=()=>reject(new Error("Canvas を開けません。"));
    frame.src="./canvas/canvas-surface.html";
    frame.hidden=true;
    document.body.append(frame);
  });
  const surface=(frame.contentWindow as Surface).dahliaCanvas;
  if (!surface) throw new Error("Canvas を開けません。");
  const [width,height]=await surface.snapshot(source,crop ?? null);
  const board=frame.contentDocument?.querySelector("svg");
  if (!board || !(width>0 && height>0)) throw new Error("空の Canvas です。");
  return svgImage(new XMLSerializer().serializeToString(board),width,height,format);
}

export async function renderCanvas(input:CanvasRender) {
  const frame=document.createElement("iframe");
  let timer:number|undefined;
  try {
    return await Promise.race([draw(frame,input),new Promise<never>((_,reject)=>{
      timer=window.setTimeout(()=>reject(new Error("Canvas の描画がタイムアウトしました。")),15000);
    })]);
  } finally { window.clearTimeout(timer); frame.remove(); }
}
