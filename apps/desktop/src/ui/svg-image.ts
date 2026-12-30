import type { CanvasImage, CanvasRender } from "../contract/canvas";

export async function svgImage(svg:string,width:number,height:number,format:CanvasRender["format"]):Promise<CanvasImage> {
  const image=new Image();
  image.src="data:image/svg+xml;charset=utf-8,"+encodeURIComponent(svg);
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
