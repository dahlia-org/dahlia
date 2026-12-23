import { checkCanvas } from "../../../../packages/ui/src/content-surface/canvas-check";

globalThis.onmessage = async ({data}:MessageEvent<Record<string,unknown>>)=>{
  try { postMessage(await checkCanvas(data)); }
  catch { postMessage("Canvas compilation failed"); }
};
