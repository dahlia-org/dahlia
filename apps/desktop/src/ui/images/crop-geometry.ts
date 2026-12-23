import type { Crop } from "../../contract/media";

export type Size = {width:number; height:number};
export type Point = {x:number; y:number};
export type PixelFrame = {left:number; top:number; right:number; bottom:number};
export type Handle = "top-left" | "top-right" | "bottom-left" | "bottom-right" | "move";

const clamp=(value:number,min:number,max:number)=>Math.max(min,Math.min(max,value));

function pixelEdge(value:number,round:(value:number)=>number) {
  const nearest=Math.round(value);
  return Math.abs(value-nearest)<=Number.EPSILON*value*2 ? nearest : round(value);
}

export function pixelFrame(crop:Crop|null,{width,height}:Size):PixelFrame {
  if (!crop) return {left:0,top:0,right:width,bottom:height};
  return {
    left:pixelEdge(crop.left*width,Math.floor), top:pixelEdge(crop.top*height,Math.floor),
    right:pixelEdge(crop.right*width,Math.ceil), bottom:pixelEdge(crop.bottom*height,Math.ceil),
  };
}

export function sameFrame(first:PixelFrame,second:PixelFrame) {
  return first.left===second.left && first.top===second.top && first.right===second.right && first.bottom===second.bottom;
}

export function validFrame({left,top,right,bottom}:PixelFrame,{width,height}:Size) {
  return left>=0 && top>=0 && right<=width && bottom<=height && right-left>=2 && bottom-top>=2;
}

export function cropRegion(frame:PixelFrame,size:Size):Crop|null {
  if (sameFrame(frame,pixelFrame(null,size))) return null;
  return {left:frame.left/size.width,top:frame.top/size.height,right:frame.right/size.width,bottom:frame.bottom/size.height};
}

export function drawFrame(start:Point,end:Point,size:Size):PixelFrame {
  const left=clamp(Math.min(start.x,end.x),0,size.width-2);
  const top=clamp(Math.min(start.y,end.y),0,size.height-2);
  return {left,top,right:clamp(Math.max(start.x,end.x),left+2,size.width),bottom:clamp(Math.max(start.y,end.y),top+2,size.height)};
}

export function adjustFrame(frame:PixelFrame,handle:Handle,delta:Point,{width,height}:Size):PixelFrame {
  const {left,top,right,bottom}=frame;
  if (handle==="move") {
    const horizontal=clamp(delta.x,-left,width-right);
    const vertical=clamp(delta.y,-top,height-bottom);
    return {left:left+horizontal,top:top+vertical,right:right+horizontal,bottom:bottom+vertical};
  }
  const fromLeft=handle.endsWith("left");
  const fromTop=handle.startsWith("top");
  return {
    left:fromLeft ? clamp(left+delta.x,0,right-2) : left,
    right:fromLeft ? right : clamp(right+delta.x,left+2,width),
    top:fromTop ? clamp(top+delta.y,0,bottom-2) : top,
    bottom:fromTop ? bottom : clamp(bottom+delta.y,top+2,height),
  };
}
