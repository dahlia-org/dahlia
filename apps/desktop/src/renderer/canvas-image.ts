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
  const image=new Image();
  image.src="data:image/svg+xml;charset=utf-8,"+encodeURIComponent(new XMLSerializer().serializeToString(board));
  await image.decode();
  const canvas=document.createElement("canvas");
  const scale=Math.min(2,3840/Math.max(width,height));
  canvas.width=Math.max(1,Math.round(width*scale));
  canvas.height=Math.max(1,Math.round(height*scale));
  const context=canvas.getContext("2d")!;
  context.fillStyle="white";
  context.fillRect(0,0,canvas.width,canvas.height);
  context.drawImage(image,0,0,canvas.width,canvas.height);
  let url=canvas.toDataURL("image/"+format,0.9);
  if (format==="webp" && !url.startsWith("data:image/webp;")) url=canvas.toDataURL("image/jpeg",0.9);
  const [header,data]=url.split(",");
  if (!data || data.length>8_000_000) throw new Error("画像を縮小してください。");
  return {width:canvas.width,height:canvas.height,mimeType:header.slice(5,-7),data};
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
