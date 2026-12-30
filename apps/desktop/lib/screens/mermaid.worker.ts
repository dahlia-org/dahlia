import { render } from "mermaid";

self.onmessage=async({data})=>{
  try {
    const {svg}=await render("diagram",data);
    self.postMessage(svg);
  } catch {
    self.postMessage(null);
  }
};
