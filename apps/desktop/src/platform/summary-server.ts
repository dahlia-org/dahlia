import type { Crop } from "../contract/media";
import { linkIdentifier } from "../contract/app-link";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";

export function imagePath(key:string,document:string,shot:string,crop:Crop|null) {
  const mac=new Bun.CryptoHasher("sha256",key).update(JSON.stringify([document,shot,crop])).digest("base64url");
  return `/images/${document}/${shot}/${mac}`;
}

export function serveSummaryImages(port:number,read:(document:string,shot:string,path:string)=>Uint8Array|undefined) {
  const hostname="127.0.0.1";
  const missing=()=>new Response(null,{status:404,headers:{"Cache-Control":"no-store"}});
  const server=Bun.serve({hostname,port,maxRequestBodySize:1024,development:false,
    error:missing,
    fetch(request,listener) {
      if (request.method!=="GET" || request.headers.get("host")!==hostname+":"+listener.port) return missing();
      const {pathname,search}=new URL(request.url);
      const [,kind,document,shot]=pathname.split("/");
      if (search || kind!=="images" || !document || !shot || !linkIdentifier.test(document) || !linkIdentifier.test(shot)) return missing();
      const data=read(document,shot,pathname);
      if (!data) return missing();
      return new Response(new Uint8Array(data),{headers:{
        "Content-Type":screenshotFormats[imageFormat(data)].mime,
        "Cache-Control":"no-store","X-Content-Type-Options":"nosniff",
      }});
    },
  });
  return server;
}
