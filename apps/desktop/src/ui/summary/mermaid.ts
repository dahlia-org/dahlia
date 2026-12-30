import { svgImage } from "../svg-image";

// Parse untrusted diagrams off the UI thread. Never mount their markup in the WebView.
async function draw(source:string,signal?:AbortSignal) {
  signal?.throwIfAborted();
  const {default:DiagramWorker}=await import("../../../lib/screens/mermaid.worker?worker&inline");
  const deadline=AbortSignal.timeout(15_000);
  const stop=signal ? AbortSignal.any([signal,deadline]) : deadline;
  stop.throwIfAborted();
  const worker=new DiagramWorker();
  try {
    const svg=await new Promise<string|null>((resolve,reject)=>{
      stop.addEventListener("abort",()=>reject(stop.reason),{once:true});
      worker.onmessage=({data})=>resolve(data);
      worker.onerror=()=>reject(new Error("Mermaid"));
      worker.postMessage(source);
    });
    if (svg===null) return null;
    const board=new DOMParser().parseFromString(svg,"image/svg+xml").documentElement;
    if (!(board instanceof SVGSVGElement)) throw new Error("Mermaid");
    const {width,height}=board.viewBox.baseVal;
    if (!(width>0 && height>0 && Number.isFinite(width+height))) throw new Error("Mermaid");
    board.setAttribute("width",String(width));
    board.setAttribute("height",String(height));
    return (await svgImage(new XMLSerializer().serializeToString(board),width,height,"png")).data;
  } finally {
    worker.terminate();
  }
}

// Serialize diagrams to bound memory use in long summaries.
let pending=Promise.resolve();
export function renderMermaid(source:string,signal?:AbortSignal) {
  const image=pending.then(()=>draw(source,signal));
  pending=image.then(()=>{},()=>{});
  return image;
}
